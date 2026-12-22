#!/bin/bash
# Scenario 4, after the reboot: the fixed registration holds.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

expected=$(cat /var/tmp/expected-agent-id)
check wait_for "the agent reports agent ID $expected" status_is ".agent_id == \"$expected\" and .registered == true"
events=$(register_events_since_reboot | tr '\n' ' ')
if [[ $events == "already_registered " ]]; then ok "journal since the reboot: already_registered only"; else fail "journal since the reboot: expected already_registered only, got: ${events:-nothing}"; rc=1; fi
exit "$rc"
