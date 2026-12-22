package config

import (
	"strings"
	"testing"
	"time"
)

// The file the package ships must load and say what the docs say.
func TestShippedConfig(t *testing.T) {
	c, err := Load("../../packaging/fake-edr.conf")
	if err != nil {
		t.Fatal(err)
	}
	if c.HeartbeatInterval != 10*time.Second || c.StatusListen != "127.0.0.1:47800" || c.LogLevel != "info" {
		t.Errorf("unexpected agent settings: %+v", c)
	}
	if c.DemoToken != "ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz" {
		t.Errorf("unexpected demo token")
	}
}

func TestDefaultsForMissingKeys(t *testing.T) {
	c, err := Parse(strings.NewReader("[agent]\n"))
	if err != nil {
		t.Fatal(err)
	}
	if c.HeartbeatInterval != 10*time.Second || c.StatusListen != "127.0.0.1:47800" || c.DemoToken != "" {
		t.Errorf("defaults not applied: %+v", c)
	}
}

func TestParseValues(t *testing.T) {
	c, err := Parse(strings.NewReader(`
; comment
[agent]
heartbeat_interval = 3
log_level = debug
[management]
tags = a, b ,, c
[update]
auto_update = true
[protection]
tamper_protection = true
`))
	if err != nil {
		t.Fatal(err)
	}
	if c.HeartbeatInterval != 3*time.Second || c.LogLevel != "debug" || !c.AutoUpdate || !c.TamperProtection {
		t.Errorf("values not parsed: %+v", c)
	}
	if strings.Join(c.Tags, "|") != "a|b|c" {
		t.Errorf("tags = %q", c.Tags)
	}
}

func TestRejects(t *testing.T) {
	cases := map[string]string{
		"unknown section":    "[agnet]\n",
		"unknown key":        "[agent]\nheartbeat = 5\n",
		"outside section":    "log_level = info\n",
		"no equals":          "[agent]\nlog_level\n",
		"zero interval":      "[agent]\nheartbeat_interval = 0\n",
		"text interval":      "[agent]\nheartbeat_interval = ten\n",
		"public listen":      "[agent]\nstatus_listen = 0.0.0.0:47800\n",
		"bad port":           "[agent]\nstatus_listen = 127.0.0.1:99999\n",
		"bad level":          "[agent]\nlog_level = loud\n",
		"http server":        "[management]\nserver_url = http://example.invalid\n",
		"bad proxy":          "[proxy]\nurl = ftp://proxy.invalid\n",
		"bad channel":        "[update]\nchannel = nightly\n",
		"yes is not boolean": "[update]\nauto_update = yes\n",
		"bad tamper boolean": "[protection]\ntamper_protection = 1\n",
	}
	for name, input := range cases {
		if _, err := Parse(strings.NewReader(input)); err == nil {
			t.Errorf("%s: accepted %q", name, input)
		}
	}
}

func TestShowRedactsToken(t *testing.T) {
	c := Default()
	c.DemoToken = "very-recognisable-token"
	out := Show(c)
	if strings.Contains(out, c.DemoToken) {
		t.Fatal("Show printed the token")
	}
	if !strings.Contains(out, "demo_token = (set, redacted)") {
		t.Errorf("Show did not mark the token as set:\n%s", out)
	}
	// What Show prints must parse back, apart from the redacted token.
	if _, err := Parse(strings.NewReader(out)); err != nil {
		t.Errorf("Show output does not parse: %v", err)
	}
}
