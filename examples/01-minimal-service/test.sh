#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

if [[ $(cat /proc/1/comm) != systemd || ${ALLOW_LIVE_TESTS:-} != yes ]]; then
    echo "refusing to run: needs systemd as PID 1 and ALLOW_LIVE_TESTS=yes" >&2
    exit 77
fi

unit=heartbeat-agent.service
program=/usr/local/libexec/heartbeat-agent
broken="broken-start.service"

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        systemctl status --no-pager "$unit" || true
        journalctl --no-pager -n 50 -u "$unit" || true
    fi
    systemctl disable --now "$unit" 2>/dev/null || true
    rm -f "/etc/systemd/system/$unit" "/run/systemd/system/$broken" "$program"
    systemctl daemon-reload
    systemctl reset-failed "$unit" "$broken" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

wait_for() { # DESCRIPTION COMMAND...
    local what=$1
    shift
    for _ in {1..30}; do
        if "$@"; then echo "ok   $what"; return 0; fi
        sleep 0.5
    done
    echo "FAIL $what" >&2
    return 1
}

expect() { # PROPERTY VALUE
    local got
    got=$(systemctl show --value -p "$1" "$unit")
    if [[ $got != "$2" ]]; then
        echo "FAIL $1: expected $2, got $got" >&2
        return 1
    fi
    echo "ok   $1=$2"
}

install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$unit" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now "$unit"

# Match on the process ID, so output from an earlier run cannot satisfy the test.
pid=$(systemctl show --value -p MainPID "$unit")
logged() { journalctl --no-pager -o cat "_PID=$pid" | grep -x "$1" >/dev/null; }

# Two heartbeats prove that it keeps running, not just that it started.
wait_for "first heartbeat is in the journal" logged "heartbeat 1"
wait_for "second heartbeat is in the journal" logged "heartbeat 2"
expect ActiveState active
expect MainPID "$pid"
expect UnitFileState enabled

# systemd also reports success when SIGTERM simply kills the process, so check
# that the agent handled the signal: code 1 means it exited, 2 means killed.
systemctl stop "$unit"
expect ActiveState inactive
expect Result success
expect ExecMainCode 1
expect ExecMainStatus 0
wait_for "the agent logged its own shutdown" logged "stopping"

# The chapter says a missing program goes unnoticed by `systemctl start` with
# Type=simple, and is reported with Type=exec. Hold it to that on every release.
start_broken() { # TYPE
    mkdir -p /run/systemd/system
    printf '[Service]\nType=%s\nExecStart=/nonexistent/program\n' "$1" >"/run/systemd/system/$broken"
    systemctl daemon-reload
    [[ $(systemctl show --value -p Type "$broken") == "$1" ]] || { echo "FAIL Type=$1 is not supported" >&2; exit 1; }
    systemctl start "$broken" 2>/dev/null
}
if ! start_broken simple; then
    echo "FAIL Type=simple reported the missing program" >&2
    exit 1
fi
echo "ok   Type=simple does not report a missing program"
if start_broken exec; then
    echo "FAIL Type=exec did not report the missing program" >&2
    exit 1
fi
echo "ok   Type=exec reports a missing program"
