package state

import (
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"testing"
	"time"
)

func TestSaveLoadClear(t *testing.T) {
	dir := t.TempDir()
	if r, err := Load(dir); err != nil || r != nil {
		t.Fatalf("empty dir: got %v, %v", r, err)
	}
	want := Registration{AgentID: "id-1", RegisteredAt: time.Date(2026, 12, 22, 10, 0, 0, 0, time.UTC), MachineID: "m"}
	if err := Save(dir, want); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(filepath.Join(dir, fileName))
	if err != nil {
		t.Fatal(err)
	}
	if fi.Mode().Perm() != 0o600 {
		t.Errorf("mode = %v, want 0600", fi.Mode().Perm())
	}
	got, err := Load(dir)
	if err != nil || got == nil || *got != want {
		t.Fatalf("Load = %+v, %v", got, err)
	}
	leftovers, _ := filepath.Glob(filepath.Join(dir, ".registration-*"))
	if len(leftovers) != 0 {
		t.Errorf("temporary files left: %v", leftovers)
	}
	if err := Clear(dir); err != nil {
		t.Fatal(err)
	}
	if r, _ := Load(dir); r != nil {
		t.Error("still registered after Clear")
	}
	if err := Clear(dir); err != nil {
		t.Errorf("second Clear: %v", err)
	}
}

func TestLoadDamaged(t *testing.T) {
	dir := t.TempDir()
	for _, content := range []string{"{not json", `{"agent_id": ""}`} {
		if err := os.WriteFile(filepath.Join(dir, fileName), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := Load(dir); err == nil {
			t.Errorf("accepted %q", content)
		}
	}
}

func TestLock(t *testing.T) {
	dir := t.TempDir()
	first, err := TryLock(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := TryLock(dir); !errors.Is(err, ErrLocked) {
		t.Fatalf("second lock: got %v, want ErrLocked", err)
	}
	if err := first.Unlock(); err != nil {
		t.Fatal(err)
	}
	again, err := TryLock(dir)
	if err != nil {
		t.Fatalf("lock after unlock: %v", err)
	}
	_ = again.Unlock()
}

func TestMachineID(t *testing.T) {
	dir := t.TempDir()
	cases := map[string]string{
		"0123456789abcdef0123456789abcdef\n": "0123456789abcdef0123456789abcdef",
		"":                                   "",
		"uninitialized\n":                    "",
		"not-hex-not-hex-not-hex-not-hex!":   "",
	}
	for content, want := range cases {
		p := filepath.Join(dir, "machine-id")
		if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		if got := MachineID(p); got != want {
			t.Errorf("MachineID(%q) = %q, want %q", content, got, want)
		}
	}
	if got := MachineID(filepath.Join(dir, "missing")); got != "" {
		t.Errorf("missing file: %q", got)
	}
}

func TestNewAgentID(t *testing.T) {
	uuid := regexp.MustCompile(`^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`)
	a, err := NewAgentID()
	if err != nil {
		t.Fatal(err)
	}
	b, _ := NewAgentID()
	if !uuid.MatchString(a) || a == b {
		t.Errorf("bad or repeated IDs: %s %s", a, b)
	}
}
