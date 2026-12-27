// Command hostvitals-agent reports the state of a Linux server over HTTP.
// It only reads. It runs no other program and sends nothing on its own.
package main

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"runtime"
	"sync/atomic"
	"syscall"
	"time"

	"hostvitals/agent/api"
	"hostvitals/agent/collect"
	"hostvitals/agent/config"
)

// version is set when a release is built.
var version = "dev"

// The service does not restart the agent after this exit status, because trying
// again would not help.
const exitBadConfig = 2

func main() {
	log.SetFlags(0) // the journal adds the time

	settings, err := config.Load(os.Args[1:], os.Stderr)
	switch {
	case errors.Is(err, flag.ErrHelp):
		return
	case err != nil:
		fmt.Fprintln(os.Stderr, "hostvitals-agent:", err)
		os.Exit(exitBadConfig)
	case settings.Version:
		fmt.Printf("hostvitals-agent %s linux/%s\n", version, runtime.GOARCH)
		return
	case settings.NewToken:
		fmt.Println(newToken())
		return
	case settings.Check:
		fmt.Println("The configuration is valid.")
		return
	}

	if err := run(settings); err != nil {
		log.Fatalln("hostvitals-agent:", err)
	}
}

func newToken() string {
	random := make([]byte, 32)
	rand.Read(random) // never fails
	return base64.RawURLEncoding.EncodeToString(random)
}

func run(settings config.Config) error {
	collector := collect.New(version)
	collector.Update()
	stop := make(chan struct{})
	defer close(stop)
	go collector.Run(stop)

	handler := api.New(collector, settings.Tokens)
	var certificate atomic.Pointer[tls.Certificate]
	certificate.Store(settings.Certificate)

	listener, err := net.Listen("tcp", settings.Listen)
	if err != nil {
		return err
	}
	scheme := "http"
	if settings.Certificate != nil {
		scheme = "https"
		listener = tls.NewListener(listener, &tls.Config{
			GetCertificate: func(*tls.ClientHelloInfo) (*tls.Certificate, error) { return certificate.Load(), nil },
		})
	}

	server := newServer(handler)
	failed := make(chan error, 1)
	go func() { failed <- server.Serve(listener) }()
	log.Printf("hostvitals-agent %s listening on %s://%s", version, scheme, listener.Addr())
	if err := notifyReady(); err != nil {
		return err
	}

	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGTERM, syscall.SIGINT)
	for {
		select {
		case err := <-failed:
			return err
		case received := <-signals:
			if received != syscall.SIGHUP {
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cancel()
				server.Shutdown(ctx) // anything still open is cut off
				return nil
			}
			next, err := config.Load(os.Args[1:], os.Stderr)
			if err != nil {
				log.Printf("not reloaded, still using the previous configuration: %v", err)
				continue
			}
			if next.Listen != settings.Listen || (next.Certificate == nil) != (settings.Certificate == nil) {
				log.Print("not reloaded: changing the address, or turning TLS on or off, needs a restart")
				continue
			}
			handler.SetTokens(next.Tokens)
			certificate.Store(next.Certificate)
			log.Printf("reloaded: %d token(s)", len(next.Tokens))
		}
	}
}

// notifyReady tells systemd that connections are accepted, so that starting the
// service takes until then. It does nothing when systemd did not start the agent.
func notifyReady() error {
	socket := os.Getenv("NOTIFY_SOCKET")
	if socket == "" {
		return nil
	}
	conn, err := net.Dial("unixgram", socket)
	if err != nil {
		return fmt.Errorf("cannot tell systemd that the agent is ready: %w", err)
	}
	defer conn.Close()
	_, err = conn.Write([]byte("READY=1"))
	return err
}

// maxConnections keeps a flood of connections from using up the server's memory.
const maxConnections = 2000

// newServer sets a limit on everything a slow or broken client could hold on to.
func newServer(handler http.Handler) *http.Server {
	var protocols http.Protocols
	protocols.SetHTTP1(true)
	var open atomic.Int64
	return &http.Server{
		Handler:                      handler,
		Protocols:                    &protocols,
		ReadTimeout:                  5 * time.Second,
		WriteTimeout:                 10 * time.Second,
		IdleTimeout:                  time.Minute,
		MaxHeaderBytes:               8 << 10,
		DisableGeneralOptionsHandler: true,
		ConnState: func(connection net.Conn, state http.ConnState) {
			switch state {
			case http.StateNew:
				if open.Add(1) > maxConnections {
					connection.Close()
				}
			case http.StateClosed, http.StateHijacked:
				open.Add(-1)
			}
		},
	}
}
