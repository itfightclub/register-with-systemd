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
settings=/etc/sysconfig/heartbeat-agent
demos=(demo-database.service demo-requires.service demo-requires-unordered.service demo-wants.service)

cleanup() {
    local rc=$? name
    if ((rc != 0)); then
        for name in "$unit" "${demos[@]}"; do show_unit "$name"; done
    fi
    systemctl stop "$unit" "${demos[@]}" 2>/dev/null || true
    for name in "$unit" "${demos[@]}"; do rm -f "/etc/systemd/system/$name"; done
    rm -f "$program" "$settings"
    systemctl daemon-reload
    systemctl reset-failed "$unit" "${demos[@]}" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

# Clears the start counter too, so one section cannot use up another's starts.
fresh_start() {
    systemctl stop "$unit"
    systemctl reset-failed "$unit" 2>/dev/null || true
    systemctl start "$unit"
}

# True once systemd has started a new process or given up.
run_ended() { # OLD-PID
    local pid
    if has_state "$unit" failed; then return 0; fi
    pid=$(prop "$unit" MainPID)
    [[ $pid != 0 && $pid != "$1" ]]
}

install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$unit" "${demos[@]}" /etc/systemd/system/
systemctl daemon-reload

echo "-- environment file"
rm -f "$settings"
fresh_start
wait_for "a missing settings file is allowed, and the default is used" \
    logged "$(prop "$unit" MainPID)" "starting, one heartbeat every 5s"
install -D -m 0644 heartbeat-agent.env "$settings"
sed -i 's/^HEARTBEAT_INTERVAL=.*/HEARTBEAT_INTERVAL=1/' "$settings"
systemctl restart "$unit"
wait_for "a changed setting takes effect after a restart" \
    logged "$(prop "$unit" MainPID)" "starting, one heartbeat every 1s"

echo "-- a setting that cannot work"
echo 'HEARTBEAT_INTERVAL=fast' >"$settings"
fresh_start
wait_for "the service has failed" has_state "$unit" failed
expect "$unit" ExecMainStatus 78
failed_pid=$(prop "$unit" ExecMainPID)
sleep 5 # longer than RestartSec=2
expect "$unit" ActiveState failed
expect "$unit" ExecMainPID "$failed_pid"
# Without RestartPreventExitStatus= the start limit would end in the same state
# a few seconds later, so check that no restart was tried at all.
expect "$unit" NRestarts 0
rm "$settings"

echo "-- restart after a crash"
fresh_start
old=$(prop "$unit" MainPID)
systemctl kill --signal=KILL "$unit"
wait_for "systemd has replaced the killed process" run_ended "$old"
expect "$unit" ActiveState active

echo "-- no restart after a deliberate stop"
systemctl stop "$unit"
sleep 5
expect "$unit" ActiveState inactive

echo "-- start limit"
fresh_start
starts=1
while ! has_state "$unit" failed; do
    ((starts <= 10)) || fail "still restarting after $starts starts"
    old=$(prop "$unit" MainPID)
    systemctl kill --signal=KILL "$unit"
    wait_for "crash $starts was handled" run_ended "$old"
    if ! has_state "$unit" failed; then starts=$((starts + 1)); fi
done
((starts == 5)) || fail "expected 5 starts before systemd gave up, got $starts"
echo "ok   systemd gave up after 5 starts (Result=$(prop "$unit" Result))"
gave_reason() { journalctl --no-pager -u "$unit" | grep "Start request repeated too quickly" >/dev/null; }
wait_for "the journal says why" gave_reason
if systemctl start "$unit" 2>/dev/null; then fail "a manual start was allowed within the interval"; fi
echo "ok   a manual start is refused as well"
systemctl reset-failed "$unit"
systemctl start "$unit"
expect "$unit" ActiveState active

echo "-- dependencies on a service that fails"
reset_demos() {
    systemctl stop "${demos[@]}"
    systemctl reset-failed "${demos[@]}" 2>/dev/null || true
}
if systemctl start demo-requires.service 2>/dev/null; then fail "Requires= with After= ignored the failure"; fi
expect demo-database.service ActiveState failed
expect demo-requires.service ActiveState inactive

reset_demos
systemctl start demo-wants.service
expect demo-database.service ActiveState failed
expect demo-wants.service ActiveState active

reset_demos
systemctl start demo-requires-unordered.service
expect demo-database.service ActiveState activating
expect demo-requires-unordered.service ActiveState active
wait_for "the database has failed" has_state demo-database.service failed
expect demo-requires-unordered.service ActiveState active
