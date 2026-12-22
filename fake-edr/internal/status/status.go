// Package status builds the agent's status report and serves it as JSON.
package status

import (
	"bufio"
	"encoding/json"
	"net/http"
	"os"
	"strings"
	"time"

	"example.com/fake-edr/internal/state"
)

// Systemd reports how the agent is being run. The agent only reports this;
// it never changes its behaviour because of it.
type Systemd struct {
	Booted       bool    `json:"booted"`
	Managed      bool    `json:"managed"`
	Unit         *string `json:"unit"`
	InvocationID *string `json:"invocation_id"`
	Error        *string `json:"error"`
}

// Messages used in Systemd.Error.
const (
	NotSystemd     = "not running on a systemd system"
	NotFromSystemd = "not started by systemd"
)

// DetectSystemd looks for systemd as PID 1 (runDir is normally
// /run/systemd/system), for INVOCATION_ID, which systemd sets for the
// processes of a unit, and for the unit in cgroupFile (/proc/self/cgroup).
func DetectSystemd(runDir string, getenv func(string) string, cgroupFile string) Systemd {
	var s Systemd
	if fi, err := os.Stat(runDir); err == nil && fi.IsDir() {
		s.Booted = true
	}
	if id := getenv("INVOCATION_ID"); id != "" {
		s.Managed = true
		s.InvocationID = &id
	}
	if s.Managed {
		if u := unitFromCgroup(cgroupFile); u != "" {
			s.Unit = &u
		}
	}
	switch {
	case !s.Booted:
		msg := NotSystemd
		s.Error = &msg
	case !s.Managed:
		msg := NotFromSystemd
		s.Error = &msg
	}
	return s
}

// unitFromCgroup returns the last *.service in the process's cgroup path.
// It handles cgroup v2 ("0::/system.slice/x.service") and v1 lines.
func unitFromCgroup(file string) string {
	f, err := os.Open(file)
	if err != nil {
		return ""
	}
	defer func() { _ = f.Close() }()
	unit := ""
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		fields := strings.SplitN(scanner.Text(), ":", 3)
		if len(fields) != 3 || (fields[0] != "0" && fields[1] != "name=systemd") {
			continue
		}
		for _, part := range strings.Split(fields[2], "/") {
			if strings.HasSuffix(part, ".service") {
				unit = part
			}
		}
	}
	return unit
}

// Status is the JSON document served on GET /status.
type Status struct {
	Registered   bool       `json:"registered"`
	RegisteredAt *time.Time `json:"registered_at"`
	AgentID      *string    `json:"agent_id"`
	MachineMatch *bool      `json:"machine_match"`
	Time         time.Time  `json:"time"`
	Systemd      Systemd    `json:"systemd"`
}

// Build makes a Status. reg is nil when the agent is not registered.
// machine_match compares the machine the agent registered on with this one.
func Build(reg *state.Registration, machineID string, now time.Time, sd Systemd) Status {
	s := Status{Time: now.UTC().Truncate(time.Second), Systemd: sd}
	if reg != nil {
		at, id := reg.RegisteredAt, reg.AgentID
		match := reg.MachineID != "" && reg.MachineID == machineID
		s.Registered, s.RegisteredAt, s.AgentID, s.MachineMatch = true, &at, &id, &match
	}
	return s
}

// Handler serves GET and HEAD /status with the Status returned by current.
func Handler(current func() Status) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/status", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		body, err := json.Marshal(current())
		if err != nil {
			http.Error(w, "internal error", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if r.Method == http.MethodGet {
			_, _ = w.Write(append(body, '\n'))
		}
	})
	return mux
}
