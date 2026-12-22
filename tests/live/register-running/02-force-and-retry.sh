#!/bin/bash
# Scenarios 5 and 12: --force registers again with a new agent ID, and a
# temporary failure (fake-edr's state is locked) is retried until it clears.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

old=$(cat /var/tmp/expected-agent-id)
lock=/var/lib/fake-edr/.lock
flock "$lock" sleep 5 &
holder=$!
check wait_for "a test process holds fake-edr's state lock" sh -c "! flock -n $lock true"
cursor=$(journal_cursor)
if out=$(/usr/libexec/fake-edr-register/fake-edr-register --force 2>&1); then
    ok "--force with a locked state exits 0 in the end"
else
    fail "--force failed: $out"
    rc=1
fi
wait "$holder"
events=$(register_events_since "$cursor" | tr '\n' ' ')
if [[ $events =~ ^(retry )+registered\ $ ]]; then ok "journal: $events"; else fail "journal: expected retries then registered, got: ${events:-nothing}"; show_register_entries "$cursor"; rc=1; fi
delays=$(register_entries_since "$cursor" | jq -r 'select(.FAKE_EDR_REGISTER_EVENT == "retry") | .FAKE_EDR_REGISTER_DELAY' | tr '\n' ' ')
if [[ $delays =~ ^2\ 4\ (8\ )?$ ]]; then ok "retry delays grow: $delays"; else fail "retry delays: expected 2 4 [8], got: ${delays:-none}"; rc=1; fi
if register_entries_since "$cursor" | jq -c 'select(.FAKE_EDR_REGISTER_EVENT == "registered" and .FAKE_EDR_REGISTER_FORCED == "true")' | grep -q .; then
    ok "journal: the registration was forced"
else
    fail "journal: no registered event with FAKE_EDR_REGISTER_FORCED=true"
    rc=1
fi
new=$(agent_id)
if [[ -n $new && $new != "$old" ]]; then ok "new agent ID ($old -> $new)"; else fail "the agent ID did not change ($old -> $new)"; rc=1; fi
if grep -qx "agent_id=$new" /var/lib/fake-edr-register/registered; then ok "the marker holds the new agent ID"; else fail "the marker does not hold $new"; rc=1; fi
check wait_for "the running agent reports the new agent ID" status_is ".agent_id == \"$new\""
printf '%s\n' "$new" >/var/tmp/expected-agent-id
exit "$rc"
