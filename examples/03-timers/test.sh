#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

# This test never starts the service itself. Every run must come from the timer.
job=heartbeat-once.service
timer=heartbeat-once.timer
program=/usr/local/libexec/heartbeat-agent
stamp=/var/lib/systemd/timers/stamp-$timer

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$timer"
        show_unit "$job"
    fi
    systemctl disable --now "$timer" 2>/dev/null || true
    systemctl stop "$job" 2>/dev/null || true
    rm -rf "/etc/systemd/system/$job" "/etc/systemd/system/$job.d" \
        "/etc/systemd/system/$timer" "/etc/systemd/system/$timer.d" "$program" "$stamp"
    systemctl daemon-reload
    systemctl reset-failed "$job" "$timer" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

override() { # UNIT LINES   (replaces the previous override; empty removes it)
    rm -rf "/etc/systemd/system/$1.d"
    if [[ -n $2 ]]; then
        mkdir -p "/etc/systemd/system/$1.d"
        printf '%b\n' "$2" >"/etc/systemd/system/$1.d/test.conf"
    fi
    systemctl daemon-reload
}

# Clears the start counter first: this test starts the timer many times.
start_timer() {
    systemctl reset-failed "$timer" 2>/dev/null || true
    systemctl start "$timer"
}

runs() { journalctl --no-pager -o cat -u "$job" | grep -cxF "heartbeat" || true; }
runs_at_least() { (($(runs) >= $1)); }
no_run_within() { # SECONDS WHAT
    local before
    before=$(runs)
    sleep "$1"
    [[ $(runs) == "$before" ]] || fail "$2"
    echo "ok   $2"
}

install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$job" "$timer" /etc/systemd/system/
rm -f "$stamp"
systemctl daemon-reload

echo "-- the schedule as shipped"
systemctl enable --now "$timer"
expect "$timer" ActiveState active
expect "$timer" UnitFileState enabled
next=$(prop "$timer" NextElapseUSecRealtime)
[[ -n $next ]] || fail "no next run is scheduled"
now=$(date +%s)
(($(date -d "$next" +%s) == (now / 900 + 1) * 900)) || fail "next run should be at the next quarter hour, got $next"
echo "ok   the next run is at $next"
systemctl stop "$timer"

# A yearly schedule keeps the clock out of the next checks.
yearly='[Timer]\nOnCalendar=\nOnCalendar=yearly'

echo "-- starting a timer does not run the job"
rm -f "$stamp"
override "$timer" "$yearly"
start_timer
no_run_within 3 "no run when the timer starts"
systemctl stop "$timer"

echo "-- catching up on a missed run"
override "$timer" "$yearly\nPersistent=false"
touch -d '2 years ago' "$stamp"
start_timer
no_run_within 3 "no catching up with Persistent=false"
systemctl stop "$timer"
override "$timer" "$yearly"
touch -d '2 years ago' "$stamp"
before=$(runs)
start_timer
wait_for "the missed run happens at once" runs_at_least $((before + 1))
systemctl stop "$timer"

echo "-- the timer runs the job again and again"
every_5s='[Timer]\nOnCalendar=\nOnCalendar=*:*:0/5\nAccuracySec=100ms'
override "$timer" "$every_5s"
before=$(runs)
start_timer
wait_for "two more runs" runs_at_least $((before + 2))
expect "$job" Result success
[[ -n $(prop "$timer" LastTriggerUSec) ]] || fail "the timer has no record of triggering"
echo "ok   the timer last triggered at $(prop "$timer" LastTriggerUSec)"
systemctl stop "$timer"
no_run_within 7 "no runs after the timer is stopped"

echo "-- a job that gets stuck"
expect "$job" TimeoutStartUSec 5min
stuck='[Service]\nExecStart=\nExecStart=/usr/bin/sleep infinity'
override "$job" "$stuck"
start_timer
wait_for "the stuck job has started" has_state "$job" activating
pid=$(prop "$job" MainPID)
sleep 11 # at least two more times on the schedule
expect "$job" MainPID "$pid"
expect "$job" ActiveState activating
systemctl stop "$timer" "$job"

override "$job" "$stuck\nTimeoutStartSec=2"
start_timer
timed_out() { [[ $(prop "$job" Result) == timeout ]]; }
wait_for "the time limit ends the stuck job" timed_out
# Keep the limit: a stuck run may already have started again, and must end too.
override "$job" '[Service]\nTimeoutStartSec=2'
before=$(runs)
wait_for "the timer carries on after the failure" runs_at_least $((before + 1))
systemctl stop "$timer"

echo "-- calendar expressions from the chapter"
for expression in '*:0/15' hourly '*-*-* 02:30' 'Mon..Fri 09:00' monthly '*-*-* 02:30 UTC'; do
    systemd-analyze calendar "$expression" >/dev/null || fail "$expression is not understood"
    echo "ok   $expression"
done
