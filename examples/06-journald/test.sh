#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

unit=heartbeat-agent.service
dropins=/etc/systemd/system/$unit.d
program=/usr/local/libexec/heartbeat-agent
settings=/etc/sysconfig/heartbeat-agent
demo="journald-demo.service"
journald=/etc/systemd/journald.conf.d/persistent.conf
hardened=../05-hardening
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$unit"
        show_unit "$demo"
    fi
    systemctl stop "$unit" "$demo" 2>/dev/null || true
    rm -f "/etc/systemd/system/$unit" "$dropins/hardening-el9.conf" "$dropins/logging.conf" \
        "/run/systemd/system/$demo" "$program" "$settings"
    rmdir "$dropins" 2>/dev/null || true
    systemctl daemon-reload
    systemctl reset-failed "$unit" "$demo" 2>/dev/null || true
    if [[ -e $journald ]]; then
        rm -f "$journald"
        rm -rf /var/log/journal
        systemctl restart systemd-journald
    fi
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

entries() { journalctl -q --no-pager -o cat "$@" | wc -l; }
found() { (($(entries "$@") > 0)); }

demo() { # SHELL-COMMANDS [LINES]   (runs a one-off service)
    mkdir -p /run/systemd/system
    printf "[Service]\nType=oneshot\n%b\nExecStart=/usr/bin/bash -c '%s'\n" "${2:-}" "$1" >"/run/systemd/system/$demo"
    systemctl daemon-reload
    systemctl start "$demo"
}

echo "-- structured entries from the hardened agent"
install -D -m 0755 ../../agent/heartbeat-agent "$program"
install -m 0644 "$hardened/$unit" /etc/systemd/system/
install -D -m 0644 "$unit.d/logging.conf" "$dropins/logging.conf"
if ((release >= 9)); then install -m 0644 "$hardened/$unit.d/hardening-el9.conf" "$dropins/"; fi
install -D -m 0644 /dev/null "$settings"
echo 'HEARTBEAT_INTERVAL=1' >"$settings"
systemctl daemon-reload
systemctl start "$unit"
wait_for "three heartbeats, found by field" found HEARTBEAT_EVENT=beat HEARTBEAT_COUNT=3
[[ $(journalctl -q --no-pager -o cat HEARTBEAT_EVENT=beat HEARTBEAT_COUNT=2) == "heartbeat 2" ]] ||
    fail "two fields together should find exactly one entry"
echo "ok   two fields together find exactly one entry"
found HEARTBEAT_EVENT=start HEARTBEAT_INTERVAL=1 || fail "the start entry lacks its interval"
echo "ok   the start entry carries the interval"
expect "$unit" KillMode mixed
systemctl stop "$unit"
wait_for "the stop entry arrives too" found HEARTBEAT_EVENT=stop

echo "-- log levels without any tool"
demo 'echo "<4>disk almost full"; echo "all is well"; sleep 1'
wait_for "a <4> prefix makes a warning" found -u "$demo" -p warning PRIORITY=4
[[ $(journalctl -q --no-pager -o cat -p warning "_SYSTEMD_UNIT=$demo") == "disk almost full" ]] ||
    fail "-p warning should show the warning only, without its prefix"
echo "ok   -p warning hides the ordinary line"

echo "-- fields without changing the program"
demo 'echo "from an unchanged program"; sleep 1' 'LogExtraFields=HEARTBEAT_SITE=lab'
wait_for "LogExtraFields= adds a field" found HEARTBEAT_SITE=lab

echo "-- fields a program cannot fake"
marker="forged-$RANDOM-$RANDOM"
printf '%s\n' "MESSAGE=$marker" _UID=12345 FORGED_TEST=yes | logger --journald
wait_for "the entry is there" found "MESSAGE=$marker" FORGED_TEST=yes _UID=0
if found "MESSAGE=$marker" _UID=12345; then fail "a program could set _UID"; fi
echo "ok   journald ignores a forged _UID"

echo "-- short-lived senders"
demo 'for i in {1..50}; do printf "MESSAGE=burst\nBURST_TEST=yes\n" | logger --journald; done; sleep 2'
all_arrived() { (($(entries BURST_TEST=yes) == 50)); }
wait_for "all 50 entries are found by their own field" all_arrived
echo "info with -u, $(entries BURST_TEST=yes "_SYSTEMD_UNIT=$demo") of 50 are found"

echo "-- recipes from the chapter"
while IFS= read -r recipe; do
    grep -qxF -e "$recipe" ../../docs/06-journald.md || fail "not in the chapter: $recipe"
    [[ -n $(bash -c "$recipe -q --no-pager") ]] || fail "finds nothing: $recipe"
    echo "ok   $recipe"
done <recipes.txt

echo "-- keeping logs on disk"
# The test container comes with this directory, and journald stores logs on disk
# whenever it exists. Remove it first, or the setting would prove nothing.
if mountpoint -q /var/log/journal; then umount --lazy /var/log/journal; fi
rm -rf /var/log/journal
systemctl restart systemd-journald
journalctl --flush
marker="lost-$RANDOM-$RANDOM"
logger -t journald-test "$marker"
wait_for "by default a new entry is stored" found "MESSAGE=$marker"
[[ ! -e /var/log/journal ]] || fail "by default logs should stay in memory"
echo "ok   by default it is in memory only"
install -D -m 0644 journald-persistent.conf "$journald"
systemctl restart systemd-journald
journalctl --flush
marker="kept-$RANDOM-$RANDOM"
logger -t journald-test "$marker"
on_disk() { found -D /var/log/journal "MESSAGE=$marker"; }
wait_for "a new entry is stored on disk" on_disk
