package status

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"example.com/fake-edr/internal/state"
)

func env(vars map[string]string) func(string) string {
	return func(k string) string { return vars[k] }
}

func writeFile(t *testing.T, content string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "cgroup")
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestDetectSystemd(t *testing.T) {
	booted := t.TempDir()
	absent := filepath.Join(booted, "absent")
	v2 := writeFile(t, "0::/system.slice/fake-edr.service\n")
	v1 := writeFile(t, "12:pids:/system.slice/fake-edr.service\n1:name=systemd:/system.slice/fake-edr.service\n")
	shell := writeFile(t, "0::/\n")

	s := DetectSystemd(booted, env(map[string]string{"INVOCATION_ID": "abc"}), v2)
	if !s.Booted || !s.Managed || s.Unit == nil || *s.Unit != "fake-edr.service" || *s.InvocationID != "abc" || s.Error != nil {
		t.Errorf("managed, cgroup v2: %+v", s)
	}
	s = DetectSystemd(booted, env(map[string]string{"INVOCATION_ID": "abc"}), v1)
	if s.Unit == nil || *s.Unit != "fake-edr.service" {
		t.Errorf("managed, cgroup v1: %+v", s)
	}
	s = DetectSystemd(booted, env(nil), shell)
	if !s.Booted || s.Managed || s.Unit != nil || s.Error == nil || *s.Error != NotFromSystemd {
		t.Errorf("started by hand: %+v", s)
	}
	s = DetectSystemd(absent, env(nil), shell)
	if s.Booted || s.Error == nil || *s.Error != NotSystemd {
		t.Errorf("no systemd: %+v", s)
	}
	s = DetectSystemd(booted, env(map[string]string{"INVOCATION_ID": "abc"}), shell)
	if s.Unit != nil {
		t.Errorf("unit %q from a cgroup without a service", *s.Unit)
	}
}

func TestBuild(t *testing.T) {
	now := time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC)
	s := Build(nil, "m1", now, Systemd{})
	if s.Registered || s.AgentID != nil || s.RegisteredAt != nil || s.MachineMatch != nil {
		t.Errorf("unregistered: %+v", s)
	}
	reg := &state.Registration{AgentID: "id", RegisteredAt: now, MachineID: "m1"}
	if s = Build(reg, "m1", now, Systemd{}); !s.Registered || !*s.MachineMatch {
		t.Errorf("same machine: %+v", s)
	}
	if s = Build(reg, "m2", now, Systemd{}); *s.MachineMatch {
		t.Error("machine_match true on another machine")
	}
	reg.MachineID = ""
	if s = Build(reg, "", now, Systemd{}); *s.MachineMatch {
		t.Error("machine_match true with no machine IDs to compare")
	}
}

func TestHandler(t *testing.T) {
	now := time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC)
	h := Handler(func() Status { return Build(nil, "", now, DetectSystemd("/nonexistent", env(nil), "/nonexistent")) })

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/status", nil))
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Type") != "application/json" {
		t.Fatalf("GET: %d %s", rec.Code, rec.Header().Get("Content-Type"))
	}
	var doc map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &doc); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"registered", "registered_at", "agent_id", "machine_match", "time", "systemd"} {
		if _, ok := doc[key]; !ok {
			t.Errorf("missing key %s in %s", key, rec.Body.String())
		}
	}
	if doc["registered"] != false || doc["agent_id"] != nil || doc["registered_at"] != nil {
		t.Errorf("unregistered document: %s", rec.Body.String())
	}
	sd := doc["systemd"].(map[string]any)
	if sd["booted"] != false || sd["error"] != NotSystemd {
		t.Errorf("systemd section: %v", sd)
	}

	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodHead, "/status", nil))
	if rec.Code != http.StatusOK || rec.Body.Len() != 0 {
		t.Errorf("HEAD: %d, %d bytes", rec.Code, rec.Body.Len())
	}
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/status", nil))
	if rec.Code != http.StatusMethodNotAllowed {
		t.Errorf("POST: %d", rec.Code)
	}
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/other", nil))
	if rec.Code != http.StatusNotFound {
		t.Errorf("GET /other: %d", rec.Code)
	}
}
