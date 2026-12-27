package main

import (
	"bytes"
	"fmt"
	"go/parser"
	"go/token"
	"io"
	"io/fs"
	"net"
	"net/http"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"os"

	"hostvitals/agent/config"
)

func TestNewTokensAreRandomAndLong(t *testing.T) {
	seen := map[string]bool{}
	for range 1000 {
		text := newToken()
		if !regexp.MustCompile(`^[A-Za-z0-9_-]{43}$`).MatchString(text) || seen[text] {
			t.Fatalf("bad token of length %d", len(text))
		}
		seen[text] = true
	}
}

// The agent must not run programs or contact anyone. No package that could do
// the first is imported, and no function that does the second is used.
func TestSourceNeverRunsProgramsOrCallsOut(t *testing.T) {
	forbidden := regexp.MustCompile(`\b(Dial\w*|DialContext|DefaultClient|http\.(Get|Post|PostForm|Head|Client|Transport|NewRequest\w*)|ForkExec|StartProcess|syscall\.Exec|RawSyscall\w*|syscall\.Syscall\w*)\b`)
	files := 0
	err := filepath.WalkDir(".", func(path string, entry fs.DirEntry, err error) error {
		if err != nil || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return err
		}
		files++
		source, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if path == "main.go" {
			// The one exception: a socket on this machine, to tell systemd that the agent is ready.
			source = bytes.Replace(source, []byte(`net.Dial("unixgram", socket)`), nil, 1)
		}
		if found := forbidden.Find(source); found != nil {
			t.Errorf("%s uses %s", path, found)
		}
		parsed, err := parser.ParseFile(token.NewFileSet(), path, source, parser.ImportsOnly)
		if err != nil {
			return err
		}
		for _, spec := range parsed.Imports {
			switch name := strings.Trim(spec.Path.Value, `"`); {
			case name == "os/exec", name == "plugin", name == "C", name == "unsafe", name == "net/http/pprof", name == "expvar":
				t.Errorf("%s imports %s", path, name)
			case strings.Contains(strings.Split(name, "/")[0], "."):
				t.Errorf("%s imports %s from outside this repository", path, name)
			}
		}
		return nil
	})
	if err != nil || files < 7 {
		t.Fatalf("read %d files: %v", files, err)
	}
}

func start(t *testing.T) string {
	t.Helper()
	server := newServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "ok") }))
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go server.Serve(listener)
	t.Cleanup(func() { server.Close() })
	return listener.Addr().String()
}

func TestSlowClientIsCutOff(t *testing.T) {
	t.Parallel()
	connection, err := net.Dial("tcp", start(t))
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	fmt.Fprint(connection, "GET / HTTP/1.1\r\nHost: x\r\n") // never finished
	began := time.Now()
	connection.SetReadDeadline(began.Add(9 * time.Second))
	io.ReadAll(connection)
	if took := time.Since(began); took > 7*time.Second {
		t.Errorf("still open after %v", took)
	}
}

func TestTooManyConnections(t *testing.T) {
	t.Parallel()
	address := start(t)
	var held []net.Conn
	for range maxConnections {
		connection, err := net.Dial("tcp", address)
		if err != nil {
			t.Fatal(err)
		}
		held = append(held, connection)
	}
	client := &http.Client{Timeout: 2 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
	if _, err := client.Get("http://" + address); err == nil {
		t.Error("the connection over the limit was accepted")
	}
	for _, connection := range held {
		connection.Close()
	}
	time.Sleep(500 * time.Millisecond)
	response, err := client.Get("http://" + address)
	if err != nil {
		t.Fatalf("no answer after the others left: %v", err)
	}
	response.Body.Close()
}

func TestOptionsAsteriskReachesTheHandler(t *testing.T) {
	connection, err := net.Dial("tcp", start(t))
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	fmt.Fprint(connection, "OPTIONS * HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
	answer, _ := io.ReadAll(connection)
	if !strings.HasSuffix(string(answer), "ok") {
		t.Errorf("got %q", answer)
	}
}

func TestSaysReadyOnlyWhenConnectionsAreAccepted(t *testing.T) {
	socket := filepath.Join(t.TempDir(), "notify")
	systemd, err := net.ListenPacket("unixgram", socket)
	if err != nil {
		t.Fatal(err)
	}
	defer systemd.Close()
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	address := free.Addr().String()

	// While the address is taken, the agent must fail without saying that it is ready.
	t.Setenv("NOTIFY_SOCKET", socket)
	if err := run(config.Config{Listen: address}); err == nil {
		t.Fatal("it should fail while the address is taken")
	}
	free.Close()

	go run(config.Config{Listen: address})
	message := make([]byte, 100)
	systemd.SetReadDeadline(time.Now().Add(5 * time.Second))
	length, _, err := systemd.ReadFrom(message)
	if err != nil || string(message[:length]) != "READY=1" {
		t.Fatalf("got %q, %v", message[:length], err)
	}
	conn, err := net.Dial("tcp", address)
	if err != nil {
		t.Fatal("it said ready too early:", err)
	}
	conn.Close()
}

func TestStartsWithoutSystemd(t *testing.T) {
	t.Setenv("NOTIFY_SOCKET", "")
	if err := notifyReady(); err != nil {
		t.Fatal(err)
	}
}
