// Command fake-edr is a demo security agent. `fake-edr run` writes a
// heartbeat to the journal every few seconds and serves its status on
// http://127.0.0.1:<port>/status. It does nothing else.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"example.com/fake-edr/internal/config"
	"example.com/fake-edr/internal/journal"
	"example.com/fake-edr/internal/state"
	"example.com/fake-edr/internal/status"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

const (
	exitOK     = 0
	exitError  = 1
	exitUsage  = 2
	exitConfig = 78 // EX_CONFIG
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return exitUsage
	}
	switch args[0] {
	case "run":
		fs := flag.NewFlagSet("run", flag.ContinueOnError)
		fs.SetOutput(stderr)
		configPath := fs.String("config", config.DefaultPath, "configuration file")
		if err := fs.Parse(args[1:]); err != nil || fs.NArg() != 0 {
			return exitUsage
		}
		return agent(*configPath, journal.New("fake-edr"), stderr)
	case "version", "--version":
		_, _ = fmt.Fprintln(stdout, "fake-edr", version)
		return exitOK
	case "help", "-h", "--help":
		usage(stdout)
		return exitOK
	default:
		usage(stderr)
		return exitUsage
	}
}

func usage(w io.Writer) {
	_, _ = fmt.Fprint(w, `usage: fake-edr run [--config FILE]
       fake-edr version

Use fake-edrctl to register, start or inspect the agent.
`)
}

func agent(configPath string, j *journal.Writer, stderr io.Writer) int {
	cfg, err := config.Load(configPath)
	if err != nil {
		_, _ = fmt.Fprintln(stderr, "fake-edr:", err)
		_ = j.Send(journal.PriErr, "cannot read the configuration: "+err.Error(), map[string]string{"FAKE_EDR_EVENT": "config_error"})
		return exitConfig
	}
	ln, err := net.Listen("tcp", cfg.StatusListen)
	if err != nil {
		_, _ = fmt.Fprintln(stderr, "fake-edr:", err)
		_ = j.Send(journal.PriErr, "cannot serve the status page: "+err.Error(), map[string]string{"FAKE_EDR_EVENT": "listen_error"})
		return exitError
	}

	sd := status.DetectSystemd("/run/systemd/system", os.Getenv, "/proc/self/cgroup")
	current := func() (status.Status, error) {
		reg, err := state.Load(state.DefaultDir)
		return status.Build(reg, state.MachineID(state.MachineIDPath), time.Now(), sd), err
	}
	srv := &http.Server{
		Handler: status.Handler(func() status.Status {
			s, _ := current() // a damaged state file reads as unregistered; heartbeats report it
			return s
		}),
		ReadHeaderTimeout: 5 * time.Second,
	}
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	startFields := map[string]string{
		"FAKE_EDR_EVENT":           "started",
		"FAKE_EDR_VERSION":         version,
		"FAKE_EDR_STATUS_LISTEN":   cfg.StatusListen,
		"FAKE_EDR_SYSTEMD_BOOTED":  strconv.FormatBool(sd.Booted),
		"FAKE_EDR_SYSTEMD_MANAGED": strconv.FormatBool(sd.Managed),
	}
	msg := fmt.Sprintf("fake-edr %s started, status on http://%s/status", version, cfg.StatusListen)
	pri := journal.PriInfo
	if sd.Error != nil {
		msg += " (" + *sd.Error + ")"
		pri = journal.PriWarning
	}
	_ = j.Send(pri, msg, startFields)
	if cfg.LogLevel == "debug" {
		_ = j.Send(journal.PriDebug, fmt.Sprintf("heartbeat every %s, management server %s", cfg.HeartbeatInterval, cfg.ServerURL), nil)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()
	ticker := time.NewTicker(cfg.HeartbeatInterval)
	defer ticker.Stop()
	heartbeat(j, current)
	for {
		select {
		case <-ctx.Done():
			shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			_ = srv.Shutdown(shutdown)
			cancel()
			_ = j.Send(journal.PriInfo, "fake-edr stopping", map[string]string{"FAKE_EDR_EVENT": "stopped"})
			return exitOK
		case err := <-serveErr:
			if !errors.Is(err, http.ErrServerClosed) {
				_ = j.Send(journal.PriErr, "status page failed: "+err.Error(), map[string]string{"FAKE_EDR_EVENT": "listen_error"})
				return exitError
			}
		case <-ticker.C:
			heartbeat(j, current)
		}
	}
}

// heartbeat writes one journal entry with the time and the registration state.
func heartbeat(j *journal.Writer, current func() (status.Status, error)) {
	s, err := current()
	fields := map[string]string{
		"FAKE_EDR_EVENT":           "heartbeat",
		"FAKE_EDR_REGISTERED":      strconv.FormatBool(s.Registered),
		"FAKE_EDR_AGENT_ID":        "none",
		"FAKE_EDR_MACHINE_MATCH":   "unknown",
		"FAKE_EDR_SYSTEMD_BOOTED":  strconv.FormatBool(s.Systemd.Booted),
		"FAKE_EDR_SYSTEMD_MANAGED": strconv.FormatBool(s.Systemd.Managed),
	}
	pri := journal.PriInfo
	msg := fmt.Sprintf("heartbeat at %s: registered=%t", s.Time.Format(time.RFC3339), s.Registered)
	if s.Registered {
		fields["FAKE_EDR_AGENT_ID"] = *s.AgentID
		fields["FAKE_EDR_MACHINE_MATCH"] = strconv.FormatBool(*s.MachineMatch)
		msg += " agent_id=" + *s.AgentID
		if !*s.MachineMatch {
			msg += " (registered on a different machine)"
			pri = journal.PriWarning
		}
	}
	if err != nil {
		msg += " (cannot read the registration: " + err.Error() + ")"
		pri = journal.PriWarning
	}
	_ = j.Send(pri, msg, fields)
}
