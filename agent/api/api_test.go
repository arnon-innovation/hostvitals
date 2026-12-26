package api

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http/httptest"
	"os"
	"reflect"
	"regexp"
	"strings"
	"testing"
	"time"

	"hostvitals/agent/collect"
)

const (
	token  = "token-one-token-one-token-one-token-one-one"
	second = "token-two-token-two-token-two-token-two-two"
)

type fake struct {
	info     collect.Info
	snapshot collect.Snapshot
	broken   bool
}

func (f *fake) Info() collect.Info { return f.info }
func (f *fake) Snapshot() collect.Snapshot {
	if f.broken {
		panic("secret detail")
	}
	return f.snapshot
}

func readFile(t *testing.T, path string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func text(s string) *string { return &s }

// example returns the server in the spec's example. The Node.js tests check that
// the spec and api/openapi.yaml have the same example.
func example(t *testing.T) (*fake, string) {
	t.Helper()
	spec := readFile(t, "../../docs/specs/agent-sdk.md")
	block := regexp.MustCompile("(?s)```json\n(.*?)```").FindStringSubmatch(spec)[1]
	var body struct {
		CollectedAt time.Time
		CPU         collect.CPU
		Memory      collect.Memory
		Load        collect.Load
		Disks       []collect.Disk
		Network     []collect.Interface
		IO          []collect.Device
	}
	if err := json.Unmarshal([]byte(block), &body); err != nil {
		t.Fatal(err)
	}
	uptime := uint64(250516)
	return &fake{
		info: collect.Info{
			Hostname: text("web-1"), OS: text("Ubuntu 24.04.3 LTS"), Kernel: text("6.8.0-117-generic"),
			Architecture: "arm64", UptimeSeconds: &uptime, AgentVersion: "0.1.0",
		},
		snapshot: collect.Snapshot(body),
	}, block
}

func call(s *Server, method, target, authorization string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, target, nil)
	if authorization != "" {
		r.Header.Set("Authorization", authorization)
	}
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	return w
}

func get(s *Server, target string) *httptest.ResponseRecorder {
	return call(s, "GET", target, "Bearer "+token)
}

func decode(t *testing.T, data string) (value map[string]any) {
	t.Helper()
	if err := json.Unmarshal([]byte(data), &value); err != nil {
		t.Fatalf("%v in %s", err, data)
	}
	return value
}

func errorCode(t *testing.T, w *httptest.ResponseRecorder) string {
	t.Helper()
	return decode(t, w.Body.String())["error"].(map[string]any)["code"].(string)
}

func TestSnapshotEqualsTheSpec(t *testing.T) {
	source, block := example(t)
	w := get(New(source, []string{token}), "/v1/snapshot")
	if got, want := decode(t, w.Body.String()), decode(t, block); w.Code != 200 || !reflect.DeepEqual(got, want) {
		t.Errorf("got %d %v\nwant %v", w.Code, got, want)
	}
}

func TestMetricsEqualOpenAPI(t *testing.T) {
	source, _ := example(t)
	_, rest, _ := strings.Cut(readFile(t, "../../api/openapi.yaml"), "\n  /metrics:\n")
	_, rest, _ = strings.Cut(rest, "example: |\n")
	var want strings.Builder
	for line := range strings.Lines(rest) {
		line, indented := strings.CutPrefix(line, strings.Repeat(" ", 16))
		if !indented {
			break
		}
		want.WriteString(line)
	}
	w := get(New(source, []string{token}), "/metrics")
	if w.Body.String() != want.String() {
		t.Errorf("got:\n%s\nwant:\n%s", w.Body, want.String())
	}
	if got := w.Header().Get("Content-Type"); got != "text/plain; version=0.0.4; charset=utf-8" {
		t.Error(got)
	}
}

func TestMissingValues(t *testing.T) {
	source := &fake{info: collect.Info{Hostname: text("a\"b\\c\nd\xff"), Architecture: "arm64", AgentVersion: "1"},
		snapshot: collect.Snapshot{IO: []collect.Device{}}}
	s := New(source, []string{token})

	body := decode(t, get(s, "/v1/snapshot").Body.String())
	if body["disks"] != nil || body["io"] == nil || body["cpu"].(map[string]any)["cores"] != nil || len(body) != 7 {
		t.Errorf("got %v", body)
	}
	want := "# HELP hostvitals_info Server and agent details.\n# TYPE hostvitals_info gauge\n" +
		`hostvitals_info{hostname="a\"b\\c\nd` + "\uFFFD" + `",architecture="arm64",agent_version="1"} 1` + "\n"
	if got := get(s, "/metrics").Body.String(); got != want {
		t.Errorf("got %q\nwant %q", got, want)
	}
}

func TestInclude(t *testing.T) {
	source, _ := example(t)
	s := New(source, []string{token})
	for query, want := range map[string]int{"include=cpu,memory": 3, "include=cpu&include=io": 3, "include=cpu%2Cio": 3, "other=1": 7, "": 7} {
		if body := decode(t, get(s, "/v1/snapshot?"+query).Body.String()); len(body) != want {
			t.Errorf("%s: got %v", query, body)
		}
	}
	for _, query := range []string{"include=gpu", "include=cpu,gpu", "include=", "include=cpu,", "include=collectedAt", "include=%zz"} {
		if w := get(s, "/v1/snapshot?"+query); w.Code != 400 || errorCode(t, w) != "invalid_parameter" {
			t.Errorf("%s: got %d %s", query, w.Code, w.Body)
		}
	}
}

func TestTokens(t *testing.T) {
	source, _ := example(t)
	s := New(source, []string{token, second})
	paths := []string{"/v1/info", "/v1/snapshot", "/metrics"}
	expect := func(want int, authorization, query string) {
		t.Helper()
		for _, path := range paths {
			w := call(s, "GET", path+query, authorization)
			if w.Code != want {
				t.Errorf("%s with %q: got %d, want %d", path, authorization, w.Code, want)
			}
			if want == 401 && (w.Header().Get("WWW-Authenticate") != "Bearer" || errorCode(t, w) != "unauthorized") {
				t.Errorf("%s: wrong 401: %v %s", path, w.Header(), w.Body)
			}
		}
	}
	expect(200, "Bearer "+token, "")
	expect(200, "Bearer "+second, "")
	for _, bad := range []string{"", "Bearer", "Bearer ", "Bearer x", "Bearer " + token + "x", "Bearer " + token[:42], token, "Basic " + token} {
		expect(401, bad, "")
	}
	expect(401, "", "?token="+token)

	s.SetTokens([]string{second})
	expect(401, "Bearer "+token, "")
	expect(200, "Bearer "+second, "")

	if w := call(s, "GET", "/healthz", ""); w.Code != 200 || w.Body.String() != `{"status":"ok"}` {
		t.Errorf("healthz: %d %s", w.Code, w.Body)
	}
}

func TestOnlyGetOnKnownPaths(t *testing.T) {
	source, _ := example(t)
	s := New(source, []string{token})
	for _, path := range []string{"/healthz", "/v1/info", "/v1/snapshot", "/metrics"} {
		for _, method := range []string{"POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "CONNECT", "TRACE"} {
			w := call(s, method, path, "Bearer "+token)
			if w.Code != 405 || w.Header().Get("Allow") != "GET" || errorCode(t, w) != "method_not_allowed" {
				t.Errorf("%s %s: got %d", method, path, w.Code)
			}
		}
	}
	for _, path := range []string{"/", "/v1", "/v1/snapshot/", "//healthz", "/v2/snapshot", "/debug/pprof/", "/v1/../healthz"} {
		if w := get(s, path); w.Code != 404 || errorCode(t, w) != "not_found" {
			t.Errorf("%s: got %d", path, w.Code)
		}
	}
}

func TestHeaders(t *testing.T) {
	source, _ := example(t)
	r := httptest.NewRequest("GET", "/v1/info", nil)
	r.Header.Set("Authorization", "Bearer "+token)
	r.Header.Set("Origin", "https://example.com")
	w := httptest.NewRecorder()
	New(source, []string{token}).ServeHTTP(w, r)
	if w.Code != 200 || w.Header().Get("Cache-Control") != "no-store" {
		t.Errorf("got %d %v", w.Code, w.Header())
	}
	for name := range w.Header() {
		if strings.HasPrefix(name, "Access-Control-") {
			t.Errorf("CORS must stay off, got %s", name)
		}
	}
}

func TestInternalErrorHidesDetailsAndTokens(t *testing.T) {
	var logged bytes.Buffer
	log.SetOutput(&logged)
	defer log.SetOutput(os.Stderr)

	w := get(New(&fake{broken: true}, []string{token}), "/v1/snapshot?token="+token)
	if w.Code != 500 || errorCode(t, w) != "internal" || strings.Contains(w.Body.String(), "secret detail") {
		t.Errorf("got %d %s", w.Code, w.Body)
	}
	if !strings.Contains(logged.String(), "secret detail") || strings.Contains(logged.String(), token) {
		t.Errorf("log: %s", logged.String())
	}
}

func TestLimitIsPerToken(t *testing.T) {
	source, _ := example(t)
	s := New(source, []string{token, second})
	for range 1000 {
		call(s, "GET", "/v1/info", "Bearer wrong")
	}
	limited := 0
	for range burst + 10 {
		w := get(s, "/v1/info")
		if w.Code == 429 {
			limited++
			if w.Header().Get("Retry-After") != "1" || errorCode(t, w) != "rate_limited" {
				t.Errorf("wrong 429: %v %s", w.Header(), w.Body)
			}
		}
	}
	if limited < 5 || limited > 10 {
		t.Errorf("%d requests were limited", limited)
	}
	if w := call(s, "GET", "/v1/info", "Bearer "+second); w.Code != 200 {
		t.Errorf("the other token got %d", w.Code)
	}
}

func TestLimiterRefills(t *testing.T) {
	clock := time.Unix(0, 0)
	l := newLimiter(func() time.Time { return clock })
	count := func() (allowed int) {
		for allowed < 1000 && l.take() == 0 {
			allowed++
		}
		return allowed
	}
	if got := count(); got != burst {
		t.Errorf("burst: %d", got)
	}
	clock = clock.Add(time.Second)
	if got := count(); got != perSecond {
		t.Errorf("after a second: %d", got)
	}
	clock = clock.Add(time.Hour)
	if got := count(); got != burst {
		t.Errorf("after an hour: %d", got)
	}
}
