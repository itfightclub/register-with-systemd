// Package config reads the agent's INI-style configuration file.
//
// Unknown sections and keys are errors, so a typo is reported instead of
// silently ignored. Only some fields change the agent's behaviour; the rest
// are parsed and validated so the file reads like a real agent's.
package config

import (
	"bufio"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

// DefaultPath is where the package installs the configuration file.
const DefaultPath = "/etc/fake-edr/fake-edr.conf"

// Config holds every setting in the file.
type Config struct {
	HeartbeatInterval time.Duration
	StatusListen      string
	LogLevel          string

	ServerURL string
	SiteID    string
	Group     string
	Tags      []string
	DemoToken string

	ProxyURL string
	NoProxy  string

	UpdateChannel string
	AutoUpdate    bool

	TamperProtection bool
}

// Default returns the settings used for keys the file leaves out.
func Default() Config {
	return Config{
		HeartbeatInterval: 10 * time.Second,
		StatusListen:      "127.0.0.1:47800",
		LogLevel:          "info",
		ServerURL:         "https://management.fake-edr.invalid",
		UpdateChannel:     "stable",
	}
}

// Load reads and validates the file at path.
func Load(path string) (Config, error) {
	f, err := os.Open(path)
	if err != nil {
		return Config{}, err
	}
	defer func() { _ = f.Close() }()
	c, err := Parse(f)
	if err != nil {
		return Config{}, fmt.Errorf("%s: %w", path, err)
	}
	return c, nil
}

type setter func(*Config, string) error

var keys = map[string]map[string]setter{
	"agent": {
		"heartbeat_interval": func(c *Config, v string) error {
			n, err := strconv.Atoi(v)
			if err != nil || n < 1 || n > 86400 {
				return fmt.Errorf("must be a whole number of seconds from 1 to 86400")
			}
			c.HeartbeatInterval = time.Duration(n) * time.Second
			return nil
		},
		"status_listen": func(c *Config, v string) error {
			if err := loopback(v); err != nil {
				return err
			}
			c.StatusListen = v
			return nil
		},
		"log_level": func(c *Config, v string) error {
			return oneOf(&c.LogLevel, v, "debug", "info", "warning")
		},
	},
	"management": {
		"server_url": func(c *Config, v string) error {
			u, err := url.Parse(v)
			if err != nil || u.Scheme != "https" || u.Host == "" {
				return fmt.Errorf("must be an https:// URL")
			}
			c.ServerURL = v
			return nil
		},
		"site_id":    func(c *Config, v string) error { c.SiteID = v; return nil },
		"group":      func(c *Config, v string) error { c.Group = v; return nil },
		"tags":       func(c *Config, v string) error { c.Tags = list(v); return nil },
		"demo_token": func(c *Config, v string) error { c.DemoToken = v; return nil },
	},
	"proxy": {
		"url": func(c *Config, v string) error {
			if v != "" {
				u, err := url.Parse(v)
				if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
					return fmt.Errorf("must be empty or an http:// or https:// URL")
				}
			}
			c.ProxyURL = v
			return nil
		},
		"no_proxy": func(c *Config, v string) error { c.NoProxy = v; return nil },
	},
	"update": {
		"channel":     func(c *Config, v string) error { return oneOf(&c.UpdateChannel, v, "stable", "beta") },
		"auto_update": func(c *Config, v string) error { return boolean(&c.AutoUpdate, v) },
	},
	"protection": {
		"tamper_protection": func(c *Config, v string) error { return boolean(&c.TamperProtection, v) },
	},
}

// Parse reads a configuration from r. Lines starting with # or ; are comments.
func Parse(r io.Reader) (Config, error) {
	c := Default()
	section := ""
	scanner := bufio.NewScanner(r)
	for n := 1; scanner.Scan(); n++ {
		line := strings.TrimSpace(scanner.Text())
		switch {
		case line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";"):
			continue
		case strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]"):
			section = strings.TrimSpace(line[1 : len(line)-1])
			if _, ok := keys[section]; !ok {
				return Config{}, fmt.Errorf("line %d: unknown section [%s]", n, section)
			}
			continue
		}
		key, value, ok := strings.Cut(line, "=")
		if !ok {
			return Config{}, fmt.Errorf("line %d: expected key = value", n)
		}
		key, value = strings.TrimSpace(key), strings.TrimSpace(value)
		if section == "" {
			return Config{}, fmt.Errorf("line %d: %s is outside any section", n, key)
		}
		set, ok := keys[section][key]
		if !ok {
			return Config{}, fmt.Errorf("line %d: unknown key %s in [%s]", n, key, section)
		}
		if err := set(&c, value); err != nil {
			return Config{}, fmt.Errorf("line %d: %s: %w", n, key, err)
		}
	}
	if err := scanner.Err(); err != nil {
		return Config{}, err
	}
	return c, nil
}

// Show renders the effective configuration with the demo token redacted.
func Show(c Config) string {
	token := "(not set)"
	if c.DemoToken != "" {
		token = "(set, redacted)"
	}
	var b strings.Builder
	fmt.Fprintf(&b, "[agent]\nheartbeat_interval = %d\nstatus_listen = %s\nlog_level = %s\n\n",
		int(c.HeartbeatInterval/time.Second), c.StatusListen, c.LogLevel)
	fmt.Fprintf(&b, "[management]\nserver_url = %s\nsite_id = %s\ngroup = %s\ntags = %s\ndemo_token = %s\n\n",
		c.ServerURL, c.SiteID, c.Group, strings.Join(c.Tags, ", "), token)
	fmt.Fprintf(&b, "[proxy]\nurl = %s\nno_proxy = %s\n\n", c.ProxyURL, c.NoProxy)
	fmt.Fprintf(&b, "[update]\nchannel = %s\nauto_update = %t\n\n", c.UpdateChannel, c.AutoUpdate)
	fmt.Fprintf(&b, "[protection]\ntamper_protection = %t\n", c.TamperProtection)
	return b.String()
}

func loopback(v string) error {
	host, port, err := net.SplitHostPort(v)
	if err != nil {
		return fmt.Errorf("must be host:port")
	}
	if p, err := strconv.Atoi(port); err != nil || p < 1 || p > 65535 {
		return fmt.Errorf("port must be 1 to 65535")
	}
	if ip := net.ParseIP(host); host != "localhost" && (ip == nil || !ip.IsLoopback()) {
		return fmt.Errorf("must listen on a loopback address only")
	}
	return nil
}

func oneOf(dst *string, v string, allowed ...string) error {
	for _, a := range allowed {
		if v == a {
			*dst = v
			return nil
		}
	}
	return fmt.Errorf("must be one of %s", strings.Join(allowed, ", "))
}

func boolean(dst *bool, v string) error {
	switch v {
	case "true":
		*dst = true
	case "false":
		*dst = false
	default:
		return fmt.Errorf("must be true or false")
	}
	return nil
}

func list(v string) []string {
	var out []string
	for _, item := range strings.Split(v, ",") {
		if item = strings.TrimSpace(item); item != "" {
			out = append(out, item)
		}
	}
	return out
}
