package config

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/pem"
	"io"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const token = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFG" // 43 characters

func save(t *testing.T, dir, name, text string, mode os.FileMode) string {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte(text), mode); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, mode); err != nil {
		t.Fatal(err)
	}
	return path
}

func certificate(t *testing.T, dir, name string) (cert, key string) {
	t.Helper()
	private, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{SerialNumber: big.NewInt(1), NotAfter: time.Now().Add(time.Hour)}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &private.PublicKey, private)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	return save(t, dir, name+".crt", string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})), 0o644),
		save(t, dir, name+".key", string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: keyDER})), 0o600)
}

// load runs Load with a configuration file and a tokens file. In the text,
// DIR stands for the directory that holds them.
func load(t *testing.T, dir, configText, tokensText string, mode os.FileMode, args ...string) (Config, error) {
	t.Helper()
	tokens := save(t, dir, "tokens", tokensText, mode)
	file := save(t, dir, "config", "tokens = "+tokens+"\n"+strings.ReplaceAll(configText, "DIR", dir), 0o640)
	return Load(append([]string{"--config", file}, args...), io.Discard)
}

func TestDefaultsAreLocalOnly(t *testing.T) {
	c, err := load(t, t.TempDir(), "", token+"\n", 0o640)
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != "127.0.0.1:9443" || c.Certificate != nil || c.AllowInsecure || len(c.Tokens) != 1 {
		t.Errorf("unexpected defaults: listen=%s insecure=%v tokens=%d", c.Listen, c.AllowInsecure, len(c.Tokens))
	}
}

func TestAccepts(t *testing.T) {
	dir := t.TempDir()
	certificate(t, dir, "a")
	withTLS := "tls-cert = DIR/a.crt\ntls-key = DIR/a.key\n"
	for name, test := range map[string]struct {
		config, tokens string
		args           []string
	}{
		"IPv6 loopback":        {config: "listen = [::1]:9443\n"},
		"comments and spaces":  {config: "# a comment\n\n  listen=127.0.0.2:1  \n"},
		"external with TLS":    {config: "listen = 0.0.0.0:9443\n" + withTLS},
		"all addresses, TLS":   {config: "listen = :9443\n" + withTLS},
		"local with TLS":       {config: withTLS},
		"insecure in the file": {config: "listen = 10.0.0.1:9443\nallow-insecure = true\n"},
		"insecure as a flag":   {config: "listen = 10.0.0.1:9443\n", args: []string{"--allow-insecure"}},
		"flag beats file":      {config: "listen = 0.0.0.0:9443\n", args: []string{"--listen", "127.0.0.1:1"}},
		"two tokens":           {tokens: "# old\n" + token + "\n# new\n" + token + "2\n"},
	} {
		t.Run(name, func(t *testing.T) {
			if test.tokens == "" {
				test.tokens = token
			}
			if _, err := load(t, dir, test.config, test.tokens, 0o600, test.args...); err != nil {
				t.Error(err)
			}
		})
	}
}

// Every mistake must stop the agent and say where it is.
func TestRejects(t *testing.T) {
	dir := t.TempDir()
	certificate(t, dir, "a")
	certificate(t, dir, "b")
	save(t, dir, "junk", "not a certificate", 0o600)
	for name, test := range map[string]struct {
		config, tokens string
		mode           os.FileMode
		args           []string
		want           string
	}{
		"unknown setting":        {config: "lisen = 127.0.0.1:1", want: `config:2: unknown setting "lisen"`},
		"action in the file":     {config: "new-token = true", want: `config:2: unknown setting "new-token"`},
		"no equals sign":         {config: "listen 127.0.0.1:1", want: "config:2: expected"},
		"no value":               {config: "listen =", want: "config:2: listen has no value"},
		"set twice":              {config: "listen = 127.0.0.1:1\nlisten = 127.0.0.1:2", want: "config:3: listen is set twice"},
		"not a boolean":          {config: "allow-insecure = maybe", want: `config:2: invalid value "maybe" for allow-insecure`},
		"no port":                {config: "listen = 127.0.0.1", want: "listen: "},
		"port 0":                 {config: "listen = 127.0.0.1:0", want: "listen: "},
		"port too high":          {config: "listen = 127.0.0.1:65536", want: "listen: "},
		"host name":              {config: "listen = localhost:9443", want: `"localhost" is not an IP address`},
		"external":               {config: "listen = 0.0.0.0:9443", want: "tls-cert and tls-key are required"},
		"external, all":          {config: "listen = :9443", want: "tls-cert and tls-key are required"},
		"external, IPv6":         {config: "listen = [::]:9443", want: "tls-cert and tls-key are required"},
		"external, refused flag": {config: "listen = 0.0.0.0:1\nallow-insecure = true", args: []string{"--allow-insecure=false"}, want: "are required"},
		"certificate only":       {config: "tls-cert = DIR/a.crt", want: "tls-key is not"},
		"key only":               {config: "tls-key = DIR/a.key", want: "tls-cert is not"},
		"no such certificate":    {config: "tls-cert = DIR/none\ntls-key = DIR/a.key", want: "none: no such file"},
		"not a certificate":      {config: "tls-cert = DIR/junk\ntls-key = DIR/a.key", want: "tls-cert and tls-key: "},
		"key of another":         {config: "tls-cert = DIR/a.crt\ntls-key = DIR/b.key", want: "does not match"},
		"no such tokens file":    {args: []string{"--tokens", filepath.Join(dir, "none")}, want: "tokens: "},
		"no tokens":              {tokens: "# nothing\n", want: "has no token"},
		"three tokens":           {tokens: token + "1\n" + token + "2\n" + token + "3\n", want: "The most is 2"},
		"short token":            {tokens: token + "\nsecret-password\n", want: "tokens:2: not a valid token"},
		"token with a space":     {tokens: token + " " + token, want: "tokens:1: not a valid token"},
		"readable by everyone":   {mode: 0o644, want: "chmod o= "},
		"unexpected argument":    {args: []string{"start"}, want: `unexpected argument "start"`},
		"unknown flag":           {args: []string{"--nope"}, want: "nope"},
	} {
		t.Run(name, func(t *testing.T) {
			if test.tokens == "" {
				test.tokens = token
			}
			if test.mode == 0 {
				test.mode = 0o640
			}
			_, err := load(t, dir, test.config, test.tokens, test.mode, test.args...)
			if err == nil || !strings.Contains(err.Error(), test.want) {
				t.Fatalf("got %v, want %q", err, test.want)
			}
			for _, secret := range []string{token, "secret-password"} {
				if strings.Contains(err.Error(), secret) {
					t.Errorf("the error shows a token: %v", err)
				}
			}
		})
	}
}

func TestMissingConfigFile(t *testing.T) {
	if _, err := Load([]string{"--config", "/does/not/exist"}, io.Discard); err == nil || !strings.Contains(err.Error(), "config: ") {
		t.Errorf("got %v", err)
	}
}
