#!/bin/bash
# Scenarios 3 and 6 at boot: the registration service runs before the agent,
# finds its marker and does nothing; the agent starts registered with the
# same agent ID.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

expected=$(cat /var/tmp/expected-agent-id)
check wait_for "the agent is active" has_state fake-edr.service active
check wait_for "the agent reports registered=true" status_is '.registered == true'
check wait_for "the agent reports agent ID $expected" status_is ".agent_id == \"$expected\""
check expect_prop fake-edr-register.service ActiveState active

done_at=$(prop fake-edr-register.service ExecMainExitTimestampMonotonic)
started_at=$(prop fake-edr.service ExecMainStartTimestampMonotonic)
if ((done_at > 0 && started_at > 0 && done_at <= started_at)); then
    ok "the registration finished before the agent started ($done_at <= $started_at)"
else
    fail "order: registration finished at $done_at, agent started at $started_at (monotonic, µs)"
    rc=1
fi

events=$(register_events_since_reboot | tr '\n' ' ')
if [[ $events == "already_registered " ]]; then
    ok "journal since the reboot: already_registered only"
else
    fail "journal since the reboot: expected already_registered only, got: ${events:-nothing}"
    rc=1
fi
if out=$(rpm -V fake-edr 2>&1); then ok "rpm -V fake-edr is clean"; else fail "rpm -V fake-edr: $out"; rc=1; fi
exit "$rc"
