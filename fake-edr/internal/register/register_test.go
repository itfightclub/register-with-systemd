package register

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"example.com/fake-edr/internal/config"
	"example.com/fake-edr/internal/state"
)

const token = "the-right-token"

func setup(t *testing.T) (config.Config, string, string) {
	t.Helper()
	cfg := config.Default()
	cfg.DemoToken = token
	dir := t.TempDir()
	mid := filepath.Join(dir, "machine-id")
	if err := os.WriteFile(mid, []byte("0123456789abcdef0123456789abcdef\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	return cfg, dir, mid
}

var now = time.Date(2026, 12, 22, 10, 0, 0, 500, time.UTC)

func TestRegister(t *testing.T) {
	cfg, dir, mid := setup(t)
	res, err := Register(cfg, dir, mid, token, false, now)
	if err != nil || res.Already {
		t.Fatalf("got %+v, %v", res, err)
	}
	if res.Registration.MachineID != "0123456789abcdef0123456789abcdef" || !res.Registration.RegisteredAt.Equal(now.Truncate(time.Second)) {
		t.Errorf("unexpected registration %+v", res.Registration)
	}
	saved, _ := state.Load(dir)
	if saved == nil || saved.AgentID != res.Registration.AgentID {
		t.Fatalf("not saved: %+v", saved)
	}
	data, _ := os.ReadFile(filepath.Join(dir, "registration.json"))
	if strings.Contains(string(data), token) {
		t.Error("the token was written to the state file")
	}
}

func TestAlreadyRegisteredKeepsIdentity(t *testing.T) {
	cfg, dir, mid := setup(t)
	first, _ := Register(cfg, dir, mid, token, false, now)
	again, err := Register(cfg, dir, mid, token, false, now.Add(time.Hour))
	if err != nil || !again.Already || again.Registration != first.Registration {
		t.Fatalf("got %+v, %v; want the first registration unchanged", again, err)
	}
}

func TestForceReplaces(t *testing.T) {
	cfg, dir, mid := setup(t)
	first, _ := Register(cfg, dir, mid, token, false, now)
	forced, err := Register(cfg, dir, mid, token, true, now.Add(time.Hour))
	if err != nil || forced.Already || forced.Registration.AgentID == first.Registration.AgentID {
		t.Fatalf("got %+v, %v; want a new agent ID", forced, err)
	}
}

func TestForceReplacesDamagedState(t *testing.T) {
	cfg, dir, mid := setup(t)
	if err := os.WriteFile(filepath.Join(dir, "registration.json"), []byte("{"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Register(cfg, dir, mid, token, false, now); err == nil {
		t.Fatal("damaged state accepted without --force")
	}
	if _, err := Register(cfg, dir, mid, token, true, now); err != nil {
		t.Fatalf("--force did not replace damaged state: %v", err)
	}
}

func TestRejectedTokenChangesNothing(t *testing.T) {
	cfg, dir, mid := setup(t)
	for _, bad := range []string{"wrong", "", token + "x", strings.ToUpper(token)} {
		_, err := Register(cfg, dir, mid, bad, false, now)
		if !errors.Is(err, ErrTokenRejected) {
			t.Errorf("token %q: got %v, want ErrTokenRejected", bad, err)
		}
		if err != nil && strings.Contains(err.Error(), token) {
			t.Error("error message contains the token")
		}
	}
	if r, _ := state.Load(dir); r != nil {
		t.Error("registered after a rejected token")
	}
}

func TestNotConfigured(t *testing.T) {
	cfg, dir, mid := setup(t)
	cfg.DemoToken = ""
	if _, err := Register(cfg, dir, mid, "", false, now); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("got %v, want ErrNotConfigured", err)
	}
}

func TestLockedIsTemporary(t *testing.T) {
	cfg, dir, mid := setup(t)
	lock, err := state.TryLock(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = lock.Unlock() }()
	if _, err := Register(cfg, dir, mid, token, false, now); !errors.Is(err, ErrTemporary) || !errors.Is(err, state.ErrLocked) {
		t.Fatalf("got %v, want ErrTemporary wrapping ErrLocked", err)
	}
}

func TestMissingStateDirIsTemporary(t *testing.T) {
	cfg, dir, mid := setup(t)
	if _, err := Register(cfg, filepath.Join(dir, "absent"), mid, token, false, now); !errors.Is(err, ErrTemporary) {
		t.Fatalf("got %v, want ErrTemporary", err)
	}
}
