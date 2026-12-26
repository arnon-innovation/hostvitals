// Package config reads and checks the agent's settings.
//
// Every setting can be given as a flag or as a "name = value" line in the
// configuration file. Flags win.
package config

import (
	"crypto/tls"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"net"
	"net/netip"
	"os"
	"strconv"
	"strings"
)

const (
	defaultFile   = "/etc/hostvitals-agent/config"
	defaultTokens = "/etc/hostvitals-agent/tokens"
	defaultListen = "127.0.0.1:9443"

	maxTokens = 2
	// minTokenLength is what 256 random bits take up in base64.
	minTokenLength = 43
)

type Config struct {
	Listen        string
	AllowInsecure bool
	Tokens        []string
	Certificate   *tls.Certificate // nil means plain HTTP

	// Actions that end the program instead of starting the agent.
	Check, NewToken, Version bool
}

// Load returns flag.ErrHelp when the user asked for help.
func Load(args []string, output io.Writer) (Config, error) {
	var c Config
	var file, tokensFile, certFile, keyFile string

	flags := flag.NewFlagSet("hostvitals-agent", flag.ContinueOnError)
	flags.SetOutput(output)
	flags.StringVar(&file, "config", defaultFile, "configuration `file`")
	flags.StringVar(&c.Listen, "listen", defaultListen, "IP `address:port` to listen on")
	flags.StringVar(&tokensFile, "tokens", defaultTokens, "`file` with one or two tokens, one per line")
	flags.StringVar(&certFile, "tls-cert", "", "certificate `file` in PEM format")
	flags.StringVar(&keyFile, "tls-key", "", "private key `file` in PEM format")
	flags.BoolVar(&c.AllowInsecure, "allow-insecure", false, "allow connections from other machines without TLS")
	flags.BoolVar(&c.Check, "check", false, "check the configuration, then exit")
	flags.BoolVar(&c.NewToken, "new-token", false, "print a new random token, then exit")
	flags.BoolVar(&c.Version, "version", false, "print the version, then exit")
	if err := flags.Parse(args); err != nil {
		return c, err
	}
	if flags.NArg() > 0 {
		return c, fmt.Errorf("unexpected argument %q", flags.Arg(0))
	}
	if c.NewToken || c.Version {
		return c, nil
	}

	if err := readFile(flags, file); err != nil {
		return c, err
	}

	external, err := isExternal(c.Listen)
	if err != nil {
		return c, err
	}
	switch {
	case certFile != "" && keyFile != "":
		certificate, err := tls.LoadX509KeyPair(certFile, keyFile)
		if err != nil {
			return c, fmt.Errorf("tls-cert and tls-key: %w", err)
		}
		c.Certificate = &certificate
	case certFile != "":
		return c, errors.New("tls-cert is set but tls-key is not")
	case keyFile != "":
		return c, errors.New("tls-key is set but tls-cert is not")
	case external && !c.AllowInsecure:
		return c, fmt.Errorf("listen: %s accepts connections from other machines, so tls-cert and tls-key are required. "+
			"If a VPN or proxy already protects the connection, set allow-insecure", c.Listen)
	}

	c.Tokens, err = readTokens(tokensFile)
	return c, err
}

func readFile(flags *flag.FlagSet, path string) error {
	fromFlags := map[string]bool{}
	flags.Visit(func(f *flag.Flag) { fromFlags[f.Name] = true })

	data, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) && !fromFlags["config"] {
		return nil
	}
	if err != nil {
		return fmt.Errorf("config: %w", err)
	}

	allowed := map[string]bool{"listen": true, "tokens": true, "tls-cert": true, "tls-key": true, "allow-insecure": true}
	seen := map[string]bool{}
	number := 0
	for line := range strings.Lines(string(data)) {
		number++
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		name, value, found := strings.Cut(line, "=")
		name, value = strings.TrimSpace(name), strings.TrimSpace(value)
		switch {
		case !found:
			return fmt.Errorf("%s:%d: expected \"name = value\"", path, number)
		case !allowed[name]:
			return fmt.Errorf("%s:%d: unknown setting %q", path, number, name)
		case seen[name]:
			return fmt.Errorf("%s:%d: %s is set twice", path, number, name)
		case value == "":
			return fmt.Errorf("%s:%d: %s has no value", path, number, name)
		}
		seen[name] = true
		if fromFlags[name] {
			continue
		}
		if err := flags.Set(name, value); err != nil {
			return fmt.Errorf("%s:%d: invalid value %q for %s", path, number, value, name)
		}
	}
	return nil
}

// isExternal reports whether other machines can reach the address.
func isExternal(listen string) (bool, error) {
	host, port, err := net.SplitHostPort(listen)
	if err != nil {
		return false, fmt.Errorf("listen: %q is not an address and port, such as %s", listen, defaultListen)
	}
	if number, err := strconv.ParseUint(port, 10, 16); err != nil || number == 0 {
		return false, fmt.Errorf("listen: %q is not a port from 1 to 65535", port)
	}
	if host == "" {
		return true, nil
	}
	address, err := netip.ParseAddr(host)
	if err != nil {
		return false, fmt.Errorf("listen: %q is not an IP address", host)
	}
	return !address.Unmap().IsLoopback(), nil
}

// readTokens names lines, never their content, in its errors.
func readTokens(path string) ([]string, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("tokens: %w", err)
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		return nil, fmt.Errorf("tokens: %w", err)
	}
	if info.Mode().Perm()&0o007 != 0 {
		return nil, fmt.Errorf("tokens: every user on this machine can access %s. Run: chmod o= %s", path, path)
	}
	data, err := io.ReadAll(file)
	if err != nil {
		return nil, fmt.Errorf("tokens: %w", err)
	}

	var tokens []string
	number := 0
	for line := range strings.Lines(string(data)) {
		number++
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if len(line) < minTokenLength || strings.ContainsFunc(line, func(r rune) bool { return r <= ' ' || r > '~' }) {
			return nil, fmt.Errorf("%s:%d: not a valid token. Create one with: hostvitals-agent --new-token", path, number)
		}
		tokens = append(tokens, line)
	}
	switch {
	case len(tokens) == 0:
		return nil, fmt.Errorf("tokens: %s has no token. Create one with: hostvitals-agent --new-token", path)
	case len(tokens) > maxTokens:
		return nil, fmt.Errorf("tokens: %s has %d tokens. The most is %d", path, len(tokens), maxTokens)
	}
	return tokens, nil
}
