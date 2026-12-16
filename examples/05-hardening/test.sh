#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

unit=heartbeat-agent.service
units=/etc/systemd/system
program=/usr/local/libexec/heartbeat-agent
probe=/usr/local/libexec/heartbeat-probe
settings=/etc/sysconfig/heartbeat-agent
listener=heartbeat-probe-listener
results=/run/heartbeat-probe-results
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")
last=7
((release >= 9)) || last=6

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$unit"
        journalctl --no-pager -n 50 -u 'heartbeat-probe-*' || true
    fi
    systemctl stop "$unit" "$listener.socket" 2>/dev/null || true
    rm -f "$units/$unit" "$units/$unit.d/hardening-el9.conf" "$program" "$probe" "$settings" "$results" \
        /run/systemd/system/heartbeat-probe-* /home/heartbeat-probe/file
    rmdir "$units/$unit.d" /home/heartbeat-probe 2>/dev/null || true
    systemctl daemon-reload
    systemctl reset-failed "$unit" 'heartbeat-probe-*' 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

echo "-- scores"
./scores.sh 2.0

echo "-- the hardened agent still works"
install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$unit" "$units/"
if ((release >= 9)); then
    install -D -m 0644 heartbeat-agent.service.d/hardening-el9.conf "$units/$unit.d/hardening-el9.conf"
else
    echo "skipped on EL$release: hardening-el9.conf"
fi
# Only root can read this file. systemd reads it before it drops privileges.
install -D -m 0600 /dev/null "$settings"
echo 'HEARTBEAT_INTERVAL=1' >"$settings"
systemctl daemon-reload
systemctl start "$unit"
pid=$(prop "$unit" MainPID)
wait_for "it reads a settings file that only root can open" logged "$pid" "starting, one heartbeat every 1s"
wait_for "it keeps running" logged "$pid" "heartbeat 3"

process() { awk -v key="$1:" '$1 == key { print $2 }' "/proc/$pid/status"; }
[[ $(process Uid) != 0 ]] || fail "the agent runs as root"
[[ $(process CapBnd) == 0000000000000000 ]] || fail "the agent can still gain capabilities"
[[ $(process NoNewPrivs) == 1 ]] || fail "the agent can still gain privileges"
[[ $(process Seccomp) == 2 ]] || fail "the agent has no system call filter"
echo "ok   the agent runs as user ID $(process Uid), with no capabilities and a system call filter"

systemctl kill --signal=KILL "$unit"
restarted() { local now; now=$(prop "$unit" MainPID); [[ $now != 0 && $now != "$pid" ]]; }
wait_for "it still restarts after a crash" restarted
pid=$(prop "$unit" MainPID)
wait_for "the new process works" logged "$pid" "heartbeat 1"
systemctl stop "$unit"
expect "$unit" Result success
wait_for "it still stops cleanly" logged "$pid" "stopping"

echo "-- each step blocks something that worked before it"
install -m 0755 probe.sh "$probe"
mkdir -p /run/systemd/system /home/heartbeat-probe
chmod 0755 /home/heartbeat-probe
echo "anyone may read this" >/home/heartbeat-probe/file
chmod 0644 /home/heartbeat-probe/file
printf '[Socket]\nListenStream=127.0.0.1:8099\nAccept=yes\n' >"/run/systemd/system/$listener.socket"
printf '[Service]\nExecStart=/usr/bin/true\n' >"/run/systemd/system/$listener@.service"
systemctl daemon-reload
systemctl start "$listener.socket"

# The step that must block each action. Before it, the action must work.
declare -A blocked_by=(
    [read-shadow]=1
    [read-home]=2
    [keep-capabilities]=3
    [see-all-users]=4
    [connect]=5
    [change-priority]=6
    [see-other-process]=7
)
for ((step = 0; step <= last; step++)); do
    name=heartbeat-probe-$step.service
    {
        ./step.sh "$step"
        printf '[Service]\nType=oneshot\nRestart=no\nExecStart=\nExecStart=%s\nStandardOutput=file:%s\n' "$probe" "$results"
    } >"/run/systemd/system/$name"
    systemctl daemon-reload
    rm -f "$results"
    systemctl start "$name"
    [[ $(wc -l <"$results") == "${#blocked_by[@]}" ]] || fail "step $step: incomplete probe results"
    while read -r action got; do
        want=allowed
        ((step < blocked_by[$action])) || want=blocked
        [[ $got == "$want" ]] || fail "step $step: $action should be $want, but is $got"
    done <"$results"
    echo "ok   step $step: $(awk '$2 == "blocked" { printf "%s%s", sep, $1; sep = ", " } END { if (!sep) printf "nothing" }' "$results") blocked"
done
