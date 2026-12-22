// Command fake-edrctl administers the fake-edr agent: registration, starting
// and stopping, and configuration. Registering never starts the agent;
// starting is always a separate step.
package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"time"

	"example.com/fake-edr/internal/config"
	"example.com/fake-edr/internal/journal"
	"example.com/fake-edr/internal/register"
	"example.com/fake-edr/internal/state"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

// Exit codes. Scripts may rely on these.
const (
	exitOK            = 0
	exitError         = 1 // unexpected; also "not registered" for management status
	exitUsage         = 2
	exitRejected      = 3  // the token was rejected
	exitUnavailable   = 69 // EX_UNAVAILABLE: control without systemd
	exitTempFail      = 75 // EX_TEMPFAIL: try again later
	exitNoPermission  = 77 // EX_NOPERM: not run as root
	exitConfiguration = 78 // EX_CONFIG: configuration missing or invalid
)

const unit = "fake-edr.service"

type app struct {
	configPath, stateDir, machineIDPath, systemdRunDir string
	stdout, stderr                                     io.Writer
	journal                                            *journal.Writer
	systemctl                                          func(args ...string) int
	now                                                func() time.Time
}

func main() {
	a := &app{
		configPath:    config.DefaultPath,
		stateDir:      state.DefaultDir,
		machineIDPath: state.MachineIDPath,
		systemdRunDir: "/run/systemd/system",
		stdout:        os.Stdout,
		stderr:        os.Stderr,
		journal:       journal.New("fake-edrctl"),
		systemctl:     systemctl,
		now:           time.Now,
	}
	os.Exit(a.run(os.Args[1:]))
}

func systemctl(args ...string) int {
	cmd := exec.Command("systemctl", args...)
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if err := cmd.Run(); err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) {
			return exit.ExitCode()
		}
		fmt.Fprintln(os.Stderr, "fake-edrctl:", err)
		return exitError
	}
	return exitOK
}

const usageText = `usage: fake-edrctl COMMAND

  management token set TOKEN [--force]   register the agent (does not start it)
  management token clear                 remove the registration
  management status [--json]             show the registration; exit 1 if not registered
  control start|stop|status              start, stop or query the agent's service
  config show                            show the configuration, token redacted
  version
`

func (a *app) run(args []string) int {
	cmd := func(words ...string) bool {
		if len(args) < len(words) {
			return false
		}
		for i, w := range words {
			if args[i] != w {
				return false
			}
		}
		return true
	}
	switch {
	case cmd("management", "token", "set"):
		return a.tokenSet(args[3:])
	case cmd("management", "token", "clear") && len(args) == 3:
		return a.tokenClear()
	case cmd("management", "status"):
		return a.managementStatus(args[2:])
	case cmd("control") && len(args) == 2:
		return a.control(args[1])
	case cmd("config", "show") && len(args) == 2:
		return a.configShow()
	case cmd("version") && len(args) == 1:
		_, _ = fmt.Fprintln(a.stdout, "fake-edrctl", version)
		return exitOK
	case cmd("help") || cmd("--help") || cmd("-h"):
		_, _ = fmt.Fprint(a.stdout, usageText)
		return exitOK
	}
	_, _ = fmt.Fprint(a.stderr, usageText)
	return exitUsage
}

func (a *app) fail(code int, format string, v ...any) int {
	_, _ = fmt.Fprintf(a.stderr, "fake-edrctl: "+format+"\n", v...)
	return code
}

// tokenSet registers the agent. The token never appears in any output or log.
func (a *app) tokenSet(args []string) int {
	var token string
	force, count := false, 0
	for _, arg := range args {
		switch {
		case arg == "--force":
			force = true
		case len(arg) > 0 && arg[0] == '-':
			return a.fail(exitUsage, "unknown option %s", arg)
		default:
			token, count = arg, count+1
		}
	}
	if count != 1 || token == "" {
		return a.fail(exitUsage, "usage: management token set TOKEN [--force]")
	}
	cfg, err := config.Load(a.configPath)
	if err != nil {
		return a.fail(exitConfiguration, "%v", err)
	}
	res, err := register.Register(cfg, a.stateDir, a.machineIDPath, token, force, a.now())
	switch {
	case errors.Is(err, register.ErrNotConfigured):
		return a.fail(exitConfiguration, "%v", err)
	case errors.Is(err, register.ErrTokenRejected):
		_ = a.journal.Send(journal.PriWarning, "registration rejected: the token did not match", map[string]string{"FAKE_EDR_EVENT": "registration_rejected"})
		return a.fail(exitRejected, "registration rejected: the token did not match")
	case errors.Is(err, fs.ErrPermission):
		return a.fail(exitNoPermission, "permission denied: run as root")
	case errors.Is(err, register.ErrTemporary):
		return a.fail(exitTempFail, "%v; try again later", err)
	case err != nil:
		return a.fail(exitError, "%v", err)
	case res.Already:
		_, _ = fmt.Fprintf(a.stdout, "already registered: agent_id=%s (use --force to register again)\n", res.Registration.AgentID)
		return exitOK
	}
	r := res.Registration
	_ = a.journal.Send(journal.PriInfo, "agent registered: agent_id="+r.AgentID, map[string]string{
		"FAKE_EDR_EVENT":    "registered",
		"FAKE_EDR_AGENT_ID": r.AgentID,
		"FAKE_EDR_FORCED":   fmt.Sprint(force),
	})
	_, _ = fmt.Fprintf(a.stdout, "registered: agent_id=%s\n", r.AgentID)
	return exitOK
}

func (a *app) tokenClear() int {
	lock, err := state.TryLock(a.stateDir)
	if errors.Is(err, fs.ErrPermission) {
		return a.fail(exitNoPermission, "permission denied: run as root")
	}
	if err != nil {
		return a.fail(exitTempFail, "%v; try again later", err)
	}
	defer func() { _ = lock.Unlock() }()
	if err := state.Clear(a.stateDir); err != nil {
		return a.fail(exitError, "%v", err)
	}
	_ = a.journal.Send(journal.PriInfo, "registration cleared", map[string]string{"FAKE_EDR_EVENT": "registration_cleared"})
	_, _ = fmt.Fprintln(a.stdout, "registration cleared")
	return exitOK
}

func (a *app) managementStatus(args []string) int {
	asJSON := len(args) == 1 && args[0] == "--json"
	if len(args) > 1 || (len(args) == 1 && !asJSON) {
		return a.fail(exitUsage, "usage: management status [--json]")
	}
	reg, err := state.Load(a.stateDir)
	if err != nil {
		return a.fail(exitError, "%v", err)
	}
	machine := state.MachineID(a.machineIDPath)
	if asJSON {
		out := map[string]any{"registered": reg != nil, "agent_id": nil, "registered_at": nil, "machine_match": nil}
		if reg != nil {
			out["agent_id"], out["registered_at"] = reg.AgentID, reg.RegisteredAt
			out["machine_match"] = reg.MachineID != "" && reg.MachineID == machine
		}
		data, _ := json.Marshal(out)
		_, _ = fmt.Fprintln(a.stdout, string(data))
	} else if reg == nil {
		_, _ = fmt.Fprintln(a.stdout, "not registered")
	} else {
		_, _ = fmt.Fprintf(a.stdout, "registered\nagent_id: %s\nregistered_at: %s\nmachine_match: %t\n",
			reg.AgentID, reg.RegisteredAt.Format(time.RFC3339), reg.MachineID != "" && reg.MachineID == machine)
	}
	if reg == nil {
		return exitError
	}
	return exitOK
}

func (a *app) control(action string) int {
	var args []string
	switch action {
	case "start", "stop":
		args = []string{action, unit}
	case "status":
		args = []string{"is-active", unit}
	default:
		return a.fail(exitUsage, "usage: control start|stop|status")
	}
	if fi, err := os.Stat(a.systemdRunDir); err != nil || !fi.IsDir() {
		return a.fail(exitUnavailable, "not a systemd system; run /opt/fake-edr/bin/fake-edr run yourself")
	}
	return a.systemctl(args...)
}

func (a *app) configShow() int {
	cfg, err := config.Load(a.configPath)
	if err != nil {
		return a.fail(exitConfiguration, "%v", err)
	}
	_, _ = fmt.Fprint(a.stdout, config.Show(cfg))
	return exitOK
}
