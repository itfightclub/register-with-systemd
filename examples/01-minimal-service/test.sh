#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

unit=heartbeat-agent.service
program=/usr/local/libexec/heartbeat-agent
broken="broken-start.service"

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$unit"
    fi
    systemctl disable --now "$unit" 2>/dev/null || true
    rm -f "/etc/systemd/system/$unit" "/run/systemd/system/$broken" "$program"
    systemctl daemon-reload
    systemctl reset-failed "$unit" "$broken" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$unit" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now "$unit"

pid=$(prop "$unit" MainPID)

# Two heartbeats prove that it keeps running, not just that it started.
wait_for "first heartbeat is in the journal" logged "$pid" "heartbeat 1"
wait_for "second heartbeat is in the journal" logged "$pid" "heartbeat 2"
expect "$unit" ActiveState active
expect "$unit" MainPID "$pid"
expect "$unit" UnitFileState enabled

# systemd also reports success when SIGTERM simply kills the process, so check
# that the agent handled the signal: code 1 means it exited, 2 means killed.
systemctl stop "$unit"
expect "$unit" ActiveState inactive
expect "$unit" Result success
expect "$unit" ExecMainCode 1
expect "$unit" ExecMainStatus 0
wait_for "the agent logged its own shutdown" logged "$pid" "stopping"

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
