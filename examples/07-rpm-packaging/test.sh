#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
# RPM_DIR must hold the packages made by build-test-packages.sh.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

unit=heartbeat-agent.service
package=heartbeat-agent
program=/usr/libexec/heartbeat-agent
settings=/etc/sysconfig/heartbeat-agent
preset=/etc/systemd/system-preset/50-heartbeat.preset
v1=("${RPM_DIR:?must name the directory with the test packages}"/v1/*.noarch.rpm)
v2=("$RPM_DIR"/v2/*.noarch.rpm)
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$unit"
    fi
    if rpm -q "$package" >/dev/null; then rpm -e "$package" || true; fi
    rm -f "$preset" "$settings" "$settings".rpm{new,save}
    systemctl daemon-reload
    systemctl reset-failed "$unit" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

enabled() { # EXPECTED
    local got
    got=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    [[ $got == "$1" ]] || fail "$unit should be $1, is ${got:-unknown}"
    echo "ok   $unit is $1"
}

# The environment a process was started with shows which unit file started it.
started_by_new_unit() { # PID
    tr '\0' '\n' <"/proc/$1/environ" | grep -qx UNIT_VERSION=2
}

# Without this, a package that lacks %systemd_post would pass: services are
# disabled by default anyway.
echo "-- install where the machine's policy enables the service"
install -D -m 0644 /dev/null "$preset"
echo "enable $unit" >"$preset"
rpm -i "${v1[@]}"
enabled enabled
expect "$unit" ActiveState inactive
rpm -e "$package"
rm "$preset"

echo "-- install with the default policy"
rpm -i "${v1[@]}"
rpm -V "$package" || fail "installed files differ from the package"
expect "$unit" FragmentPath "/usr/lib/systemd/system/$unit"
expect "$unit" NeedDaemonReload no
enabled disabled
expect "$unit" ActiveState inactive
dropin=no
if [[ $(prop "$unit" DropInPaths) == *hardening-el9.conf* ]]; then dropin=yes; fi
if ((release >= 9)); then wanted=yes; else wanted=no; fi
[[ $dropin == "$wanted" ]] || fail "extra hardening: expected $wanted, got $dropin"
echo "ok   extra hardening for EL9 and later: $dropin"

echo "-- the administrator enables it and changes a setting"
sed -i 's/^HEARTBEAT_INTERVAL=.*/HEARTBEAT_INTERVAL=1/' "$settings"
systemctl enable --now "$unit"
old_pid=$(prop "$unit" MainPID)
wait_for "version 1 runs with the changed setting" \
    logged "$old_pid" "starting, one heartbeat every 1s"
if started_by_new_unit "$old_pid"; then fail "version 1 already has the marker of version 2"; fi

echo "-- upgrade while running"
rpm -U "${v2[@]}"
restarted() {
    local pid
    pid=$(prop "$unit" MainPID)
    ((pid != 0 && pid != old_pid))
}
wait_for "the upgrade restarts the service" restarted
new_pid=$(prop "$unit" MainPID)
wait_for "the new program runs, with the administrator's setting" \
    logged "$new_pid" "version 2 starting, one heartbeat every 1s"
started_by_new_unit "$new_pid" || fail "the service was restarted with the old unit"
echo "ok   it was started by the new unit"
expect "$unit" NeedDaemonReload no
enabled enabled
grep -qx 'HEARTBEAT_INTERVAL=10' "$settings.rpmnew" || fail "the new default settings are missing"
echo "ok   the new default settings are in $settings.rpmnew"

echo "-- change version while stopped"
systemctl stop "$unit"
rpm -U --oldpackage "${v1[@]}"
# A wrong restart could come a moment later, so give it time to show up.
sleep 3
expect "$unit" ActiveState inactive
enabled enabled

echo "-- removal"
systemctl start "$unit"
last_pid=$(prop "$unit" MainPID)
wait_for "the service runs again" logged "$last_pid" "heartbeat 1"
rpm -e "$package"
[[ ! -e /proc/$last_pid ]] || fail "the process is still running"
echo "ok   the process is gone"
wait_for "the last run ended cleanly" logged "$last_pid" "stopping"
expect "$unit" LoadState not-found
[[ ! -L /etc/systemd/system/multi-user.target.wants/$unit ]] || fail "the enable link is still there"
echo "ok   the enable link is gone"
[[ ! -e $program && ! -e /usr/lib/systemd/system/$unit && ! -e /usr/lib/systemd/system/$unit.d ]] ||
    fail "files were left behind"
echo "ok   the program and unit files are gone"
grep -qx 'HEARTBEAT_INTERVAL=1' "$settings.rpmsave" || fail "the changed settings were lost"
echo "ok   the changed settings are in $settings.rpmsave"
