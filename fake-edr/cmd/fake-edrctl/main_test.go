package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"example.com/fake-edr/internal/journal"
)

const token = "ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz"

type testApp struct {
	*app
	out, errs, logs *bytes.Buffer
	calls           [][]string
}

func newTestApp(t *testing.T) *testApp {
	t.Helper()
	dir := t.TempDir()
	conf := filepath.Join(dir, "fake-edr.conf")
	mid := filepath.Join(dir, "machine-id")
	state := filepath.Join(dir, "state")
	run := filepath.Join(dir, "run-systemd")
	for _, d := range []string{state, run} {
		if err := os.Mkdir(d, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(conf, []byte("[management]\ndemo_token = "+token+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(mid, []byte("0123456789abcdef0123456789abcdef\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	ta := &testApp{out: &bytes.Buffer{}, errs: &bytes.Buffer{}, logs: &bytes.Buffer{}}
	ta.app = &app{
		configPath: conf, stateDir: state, machineIDPath: mid, systemdRunDir: run,
		stdout: ta.out, stderr: ta.errs,
		journal:   &journal.Writer{Identifier: "fake-edrctl", Socket: filepath.Join(dir, "no-journal"), Fallback: ta.logs},
		systemctl: func(args ...string) int { ta.calls = append(ta.calls, args); return 0 },
		now:       func() time.Time { return time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC) },
	}
	return ta
}

func (ta *testApp) noTokenAnywhere(t *testing.T) {
	t.Helper()
	for name, b := range map[string]*bytes.Buffer{"stdout": ta.out, "stderr": ta.errs, "journal": ta.logs} {
		if strings.Contains(b.String(), token) {
			t.Errorf("the token appeared on %s", name)
		}
	}
}

func TestTokenSetAndStatus(t *testing.T) {
	ta := newTestApp(t)
	if code := ta.run([]string{"management", "status"}); code != exitError || !strings.Contains(ta.out.String(), "not registered") {
		t.Fatalf("status before: %d %q", code, ta.out.String())
	}
	if code := ta.run([]string{"management", "token", "set", token}); code != exitOK {
		t.Fatalf("token set: %d %s", code, ta.errs.String())
	}
	// journald would record this command line, token included, in _CMDLINE.
	if ta.logs.Len() != 0 {
		t.Errorf("token set wrote to the journal: %q", ta.logs.String())
	}
	if code := ta.run([]string{"management", "status", "--json"}); code != exitOK || !strings.Contains(ta.out.String(), `"registered":true`) {
		t.Errorf("status after: %d %q", code, ta.out.String())
	}
	if code := ta.run([]string{"management", "token", "set", token}); code != exitOK || !strings.Contains(ta.out.String(), "already registered") {
		t.Errorf("second token set: %d %q", code, ta.out.String())
	}
	before := ta.out.Len()
	if code := ta.run([]string{"management", "token", "set", "--force", token}); code != exitOK || !strings.Contains(ta.out.String()[before:], "registered: agent_id=") {
		t.Errorf("forced token set: %d %q", code, ta.out.String()[before:])
	}
	if ta.logs.Len() != 0 {
		t.Errorf("token set --force wrote to the journal: %q", ta.logs.String())
	}
	if code := ta.run([]string{"management", "token", "clear"}); code != exitOK {
		t.Errorf("clear: %d", code)
	}
	if code := ta.run([]string{"management", "status"}); code != exitError {
		t.Errorf("status after clear: %d", code)
	}
	ta.noTokenAnywhere(t)
}

func TestTokenRejected(t *testing.T) {
	ta := newTestApp(t)
	if code := ta.run([]string{"management", "token", "set", "wrong-token"}); code != exitRejected {
		t.Fatalf("got %d, want %d", code, exitRejected)
	}
	if strings.Contains(ta.errs.String()+ta.logs.String(), "wrong-token") {
		t.Error("the rejected token was printed or logged")
	}
	if ta.logs.Len() != 0 {
		t.Errorf("a rejected token set wrote to the journal: %q", ta.logs.String())
	}
	ta.noTokenAnywhere(t)
}

func TestExitCodes(t *testing.T) {
	cases := []struct {
		name  string
		args  []string
		setup func(*testApp)
		want  int
	}{
		{"no args", nil, nil, exitUsage},
		{"unknown", []string{"frobnicate"}, nil, exitUsage},
		{"token missing", []string{"management", "token", "set"}, nil, exitUsage},
		{"two tokens", []string{"management", "token", "set", "a", "b"}, nil, exitUsage},
		{"unknown option", []string{"management", "token", "set", "--now", token}, nil, exitUsage},
		{"bad config", []string{"management", "token", "set", token}, func(ta *testApp) {
			_ = os.WriteFile(ta.configPath, []byte("[agent]\nnope = 1\n"), 0o600)
		}, exitConfiguration},
		{"no demo token", []string{"management", "token", "set", token}, func(ta *testApp) {
			_ = os.WriteFile(ta.configPath, []byte("[agent]\n"), 0o600)
		}, exitConfiguration},
		{"state dir missing", []string{"management", "token", "set", token}, func(ta *testApp) {
			_ = os.Remove(ta.stateDir)
		}, exitTempFail},
		{"control without systemd", []string{"control", "start"}, func(ta *testApp) {
			_ = os.Remove(ta.systemdRunDir)
		}, exitUnavailable},
		{"bad control action", []string{"control", "restart"}, nil, exitUsage},
	}
	for _, c := range cases {
		ta := newTestApp(t)
		if c.setup != nil {
			c.setup(ta)
		}
		if got := ta.run(c.args); got != c.want {
			t.Errorf("%s: got %d, want %d (%s)", c.name, got, c.want, ta.errs.String())
		}
		ta.noTokenAnywhere(t)
	}
}

func TestControlUsesSystemctl(t *testing.T) {
	ta := newTestApp(t)
	for _, action := range []string{"start", "stop", "status"} {
		if code := ta.run([]string{"control", action}); code != exitOK {
			t.Errorf("control %s: %d", action, code)
		}
	}
	got := make([]string, len(ta.calls))
	for i, c := range ta.calls {
		got[i] = strings.Join(c, " ")
	}
	want := "start fake-edr.service|stop fake-edr.service|is-active fake-edr.service"
	if strings.Join(got, "|") != want {
		t.Errorf("systemctl calls = %q, want %q", strings.Join(got, "|"), want)
	}
}

func TestConfigShowRedacts(t *testing.T) {
	ta := newTestApp(t)
	if code := ta.run([]string{"config", "show"}); code != exitOK {
		t.Fatalf("config show: %d", code)
	}
	if !strings.Contains(ta.out.String(), "(set, redacted)") {
		t.Errorf("output: %q", ta.out.String())
	}
	ta.noTokenAnywhere(t)
}
