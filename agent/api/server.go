// Package api answers HTTP requests as described in api/openapi.yaml.
package api

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"hostvitals/agent/collect"
)

// Source provides the values to send.
type Source interface {
	Info() collect.Info
	Snapshot() collect.Snapshot
}

type Server struct {
	source  Source
	clients atomic.Pointer[[]client]
}

// client is one token. The agent keeps its hash, and limits each token
// separately, so requests without a valid token cannot use up the limit.
type client struct {
	hash    [sha256.Size]byte
	limiter *limiter
}

func New(source Source, tokens []string) *Server {
	s := &Server{source: source}
	s.SetTokens(tokens)
	return s
}

// SetTokens replaces the accepted tokens while the server is running.
func (s *Server) SetTokens(tokens []string) {
	clients := make([]client, len(tokens))
	for i, token := range tokens {
		clients[i] = client{sha256.Sum256([]byte(token)), newLimiter(time.Now)}
	}
	s.clients.Store(&clients)
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	defer func() {
		if problem := recover(); problem != nil {
			log.Printf("internal error on %s: %v", r.URL.Path, problem)
			sendError(w, http.StatusInternalServerError, "internal", "The agent failed to handle the request.")
		}
	}()

	var handle func(http.ResponseWriter, *http.Request)
	switch r.URL.Path {
	case "/healthz":
	case "/v1/info":
		handle = s.info
	case "/v1/snapshot":
		handle = s.snapshot
	case "/metrics":
		handle = s.metrics
	default:
		sendError(w, http.StatusNotFound, "not_found", "No such endpoint.")
		return
	}
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", http.MethodGet)
		sendError(w, http.StatusMethodNotAllowed, "method_not_allowed", "Only GET is supported.")
		return
	}
	if handle == nil {
		sendJSON(w, http.StatusOK, map[string]string{"status": "ok"})
		return
	}

	client := s.authenticate(r)
	if client == nil {
		w.Header().Set("WWW-Authenticate", "Bearer")
		sendError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token.")
		return
	}
	if wait := client.limiter.take(); wait > 0 {
		w.Header().Set("Retry-After", strconv.Itoa(wait))
		sendError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests.")
		return
	}
	handle(w, r)
}

func (s *Server) authenticate(r *http.Request) *client {
	scheme, token, _ := strings.Cut(r.Header.Get("Authorization"), " ")
	if !strings.EqualFold(scheme, "Bearer") {
		return nil
	}
	hash := sha256.Sum256([]byte(token))
	var match *client
	clients := *s.clients.Load()
	for i := range clients {
		if subtle.ConstantTimeCompare(hash[:], clients[i].hash[:]) == 1 {
			match = &clients[i]
		}
	}
	return match
}

func (s *Server) info(w http.ResponseWriter, _ *http.Request) {
	sendJSON(w, http.StatusOK, s.source.Info())
}

func (s *Server) snapshot(w http.ResponseWriter, r *http.Request) {
	snapshot := s.source.Snapshot()
	groups := map[string]any{
		"cpu":     snapshot.CPU,
		"memory":  snapshot.Memory,
		"load":    snapshot.Load,
		"disks":   snapshot.Disks,
		"network": snapshot.Network,
		"io":      snapshot.IO,
	}

	wanted, err := include(r.URL.RawQuery)
	if err != nil {
		sendError(w, http.StatusBadRequest, "invalid_parameter", err.Error())
		return
	}
	body := groups
	if wanted != nil {
		body = map[string]any{}
		for _, name := range wanted {
			group, known := groups[name]
			if !known {
				sendError(w, http.StatusBadRequest, "invalid_parameter", "Unknown group in include: "+name+".")
				return
			}
			body[name] = group
		}
	}
	body["collectedAt"] = snapshot.CollectedAt.UTC().Format(time.RFC3339)
	sendJSON(w, http.StatusOK, body)
}

// include returns nil when the parameter was left out.
func include(query string) ([]string, error) {
	values, err := url.ParseQuery(query)
	if err != nil {
		return nil, errors.New("The query is not valid.")
	}
	if !values.Has("include") {
		return nil, nil
	}
	names := strings.Split(strings.Join(values["include"], ","), ",")
	for _, name := range names {
		if name == "" {
			return nil, errors.New("include must not be empty.")
		}
	}
	return names, nil
}

func (s *Server) metrics(w http.ResponseWriter, _ *http.Request) {
	send(w, http.StatusOK, "text/plain; version=0.0.4; charset=utf-8", prometheus(s.source.Info(), s.source.Snapshot()))
}

func sendError(w http.ResponseWriter, status int, code, message string) {
	sendJSON(w, status, map[string]any{"error": map[string]string{"code": code, "message": message}})
}

func sendJSON(w http.ResponseWriter, status int, body any) {
	data, err := json.Marshal(body)
	if err != nil {
		panic(err)
	}
	send(w, status, "application/json; charset=utf-8", data)
}

func send(w http.ResponseWriter, status int, contentType string, body []byte) {
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	w.Write(body) // fails only when the client has gone
}
