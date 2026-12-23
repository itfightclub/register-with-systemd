#!/bin/bash
# Scenario 1, after the reboot: still not enabled or running. Started by
# hand, the agent runs, reports itself unregistered on /status and in the
# journal, and reports how systemd runs it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

check expect_enabled fake-edr.service disabled
check expect_prop fake-edr.service ActiveState inactive

systemctl start fake-edr.service || { fail "systemctl start fake-edr"; show_unit fake-edr.service; exit 1; }
check expect_prop fake-edr.service ActiveState active
pid=$(prop fake-edr.service MainPID)
invocation=$(prop fake-edr.service InvocationID)

check wait_for "/status answers" status_json
check wait_for "/status says registered=false with null identity" \
    status_is '.registered == false and .agent_id == null and .registered_at == null and .machine_match == null'
check wait_for "/status says systemd booted it and runs it as fake-edr.service" \
    status_is ".systemd.booted and .systemd.managed and .systemd.unit == \"fake-edr.service\" and .systemd.invocation_id == \"$invocation\" and .systemd.error == null"

check wait_for "journal: heartbeat from PID $pid with FAKE_EDR_REGISTERED=false" \
    journal_has "$pid" FAKE_EDR_EVENT=heartbeat FAKE_EDR_REGISTERED=false FAKE_EDR_SYSTEMD_MANAGED=true
message=$(journalctl --no-pager -q -o cat "_PID=$pid" FAKE_EDR_EVENT=heartbeat | tail -n 1)
if [[ $message =~ ^heartbeat\ at\ [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z:\ registered=false$ ]]; then
    ok "heartbeat message has the time and the state: $message"
else
    fail "unexpected heartbeat message: $message"
    rc=1
fi

# The vendor's control tool: registering is separate from starting.
out=$(fake-edrctl management status)
code=$?
if [[ $code == 1 && $out == "not registered" ]]; then ok "fake-edrctl management status: not registered (exit 1)"; else fail "management status: exit $code, $out"; rc=1; fi
check fake-edrctl control stop
check expect_prop fake-edr.service ActiveState inactive
check fake-edrctl control start
check expect_prop fake-edr.service ActiveState active
if fake-edrctl control status >/dev/null; then ok "fake-edrctl control status: active"; else fail "fake-edrctl control status"; rc=1; fi

# Started by hand, outside any unit: the agent says so.
systemctl stop fake-edr.service
/opt/fake-edr/bin/fake-edr run >/dev/null 2>&1 &
manual=$!
check wait_for "/status from a hand-started agent says it was not started by systemd" \
    status_is '.systemd.booted and (.systemd.managed | not) and .systemd.error == "not started by systemd"'
kill "$manual"
wait "$manual" 2>/dev/null

if ((rc)); then show_unit fake-edr.service; fi
exit "$rc"
