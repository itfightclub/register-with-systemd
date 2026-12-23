#!/bin/bash
# Scenario 2b: with the agent already running and unregistered, installing
# fake-edr-register registers it without restarting it. The same process
# reports registered=false, then registered=true.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

use_repo register-with-systemd good
dnf_only register-with-systemd install 'fake-edr-1.0.0-1' >/dev/null 2>&1 || { fail "dnf install fake-edr-1.0.0-1"; exit 1; }
systemctl start fake-edr.service || { fail "systemctl start fake-edr"; exit 1; }
check wait_for "the agent reports registered=false" status_is '.registered == false'
pid=$(prop fake-edr.service MainPID)
check wait_for "journal: PID $pid reported registered=false" \
    journal_has "$pid" FAKE_EDR_EVENT=heartbeat FAKE_EDR_REGISTERED=false

if out=$(dnf_only register-with-systemd install 'fake-edr-register-1.0.0-1.*' 2>&1); then
    ok "dnf installed fake-edr-register"
else
    fail "dnf install fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
check wait_for "the marker is written" test -s /var/lib/fake-edr-register/registered
check wait_for "the agent reports registered=true" status_is '.registered == true'
check wait_for "journal: the same PID $pid reported registered=true" \
    journal_has "$pid" FAKE_EDR_EVENT=heartbeat FAKE_EDR_REGISTERED=true
check expect_prop fake-edr.service MainPID "$pid"
check expect_enabled fake-edr.service enabled
check expect_enabled fake-edr-register.service enabled
agent_id >/var/tmp/expected-agent-id
exit "$rc"
