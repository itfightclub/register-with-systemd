#!/bin/bash
# Scenario 6: running the registration again on the same machine does
# nothing: no new registration, and the agent is not disturbed.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

expected=$(cat /var/tmp/expected-agent-id)
pid=$(prop fake-edr.service MainPID)
cursor=$(journal_cursor)
if out=$(/usr/libexec/fake-edr-register/fake-edr-register 2>&1); then ok "a second run exits 0"; else fail "a second run failed: $out"; rc=1; fi
events=$(register_events_since "$cursor" | tr '\n' ' ')
if [[ $events == "already_registered " ]]; then ok "journal: already_registered only"; else fail "journal: expected already_registered only, got: ${events:-nothing}"; show_register_entries "$cursor"; rc=1; fi
if [[ $(agent_id) == "$expected" ]]; then ok "the agent ID is unchanged"; else fail "the agent ID changed to $(agent_id)"; rc=1; fi
check expect_prop fake-edr.service MainPID "$pid"
exit "$rc"
