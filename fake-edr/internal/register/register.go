// Package register checks a registration token and records the registration.
//
// This is a demo: the "management server" is a value in the local
// configuration file. A real agent would send the token to its server.
package register

import (
	"crypto/subtle"
	"errors"
	"fmt"
	"time"

	"example.com/fake-edr/internal/config"
	"example.com/fake-edr/internal/state"
)

var (
	// ErrNotConfigured means the configuration has no demo_token to check against.
	ErrNotConfigured = errors.New("the configuration has no demo_token")
	// ErrTokenRejected means the token did not match.
	ErrTokenRejected = errors.New("the token was rejected")
	// ErrTemporary wraps failures that may succeed on a later try.
	ErrTemporary = errors.New("temporary failure")
)

// Result describes what Register did.
type Result struct {
	Registration state.Registration
	// Already is true when the agent was registered before and nothing changed.
	Already bool
}

// Register checks token and, if it matches, records a registration in dir.
// An existing registration is kept unless force is set. The token itself is
// never stored or returned.
func Register(cfg config.Config, dir, machineIDPath, token string, force bool, now time.Time) (Result, error) {
	if cfg.DemoToken == "" {
		return Result{}, ErrNotConfigured
	}
	if subtle.ConstantTimeCompare([]byte(token), []byte(cfg.DemoToken)) != 1 {
		return Result{}, ErrTokenRejected
	}
	lock, err := state.TryLock(dir)
	if err != nil {
		return Result{}, fmt.Errorf("%w: %w", ErrTemporary, err)
	}
	defer func() { _ = lock.Unlock() }()

	existing, err := state.Load(dir)
	if err != nil && !force {
		return Result{}, fmt.Errorf("%w (use --force to replace it)", err)
	}
	if existing != nil && !force {
		return Result{Registration: *existing, Already: true}, nil
	}
	id, err := state.NewAgentID()
	if err != nil {
		return Result{}, err
	}
	r := state.Registration{
		AgentID:      id,
		RegisteredAt: now.UTC().Truncate(time.Second),
		MachineID:    state.MachineID(machineIDPath),
	}
	if err := state.Save(dir, r); err != nil {
		return Result{}, fmt.Errorf("%w: %w", ErrTemporary, err)
	}
	return Result{Registration: r}, nil
}
