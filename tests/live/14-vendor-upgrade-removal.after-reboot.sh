#!/bin/bash
# Scenario 14: the vendor package's own scriptlets work on this release.
# An upgrade keeps the admin's choice (enabled) and restarts a running agent
# with the new version; removal stops and disables it and systemd forgets the
# unit. Runs last: it removes fake-edr.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
# shellcheck source=../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

systemctl enable --now fake-edr.service >/dev/null 2>&1 || { fail "enable --now fake-edr"; exit 1; }
check wait_for "agent answers before the upgrade" status_json
old_pid=$(prop fake-edr.service MainPID)
check wait_for "journal: release 1 started as PID $old_pid" \
    journal_has "$old_pid" FAKE_EDR_EVENT=started FAKE_EDR_VERSION=1.0.0-1

if out=$(dnf_only register-with-systemd upgrade fake-edr 2>&1); then
    ok "dnf upgraded fake-edr"
else
    fail "dnf upgrade fake-edr:"
    printf '%s\n' "$out" >&2
    exit 1
fi
rpm -q fake-edr-1.0.0-2 >/dev/null && ok "fake-edr-1.0.0-2 is installed" || { fail "fake-edr-1.0.0-2 is not installed"; rc=1; }
check expect_enabled fake-edr.service enabled
check wait_for "agent is active after the upgrade" sh -c '[ "$(systemctl show --value -p ActiveState fake-edr.service)" = active ]'
new_pid=$(prop fake-edr.service MainPID)
if [[ $new_pid != "$old_pid" && $new_pid != 0 ]]; then ok "the upgrade restarted the agent ($old_pid -> $new_pid)"; else fail "the agent was not restarted by the upgrade (PID $new_pid)"; rc=1; fi
check wait_for "journal: release 2 started as PID $new_pid" \
    journal_has "$new_pid" FAKE_EDR_EVENT=started FAKE_EDR_VERSION=1.0.0-2

if out=$(dnf -y remove fake-edr 2>&1); then
    ok "dnf removed fake-edr"
else
    fail "dnf remove fake-edr:"
    printf '%s\n' "$out" >&2
    exit 1
fi
check expect_prop fake-edr.service ActiveState inactive
check expect_prop fake-edr.service LoadState not-found
if [[ -e /etc/systemd/system/multi-user.target.wants/fake-edr.service ]]; then
    fail "the enable symlink is still there after removal"
    rc=1
else
    ok "removal disabled the agent"
fi
if status_json >/dev/null; then fail "something still answers on $status_url"; rc=1; else ok "nothing answers on $status_url"; fi
exit "$rc"
