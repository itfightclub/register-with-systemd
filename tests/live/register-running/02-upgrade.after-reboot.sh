#!/bin/bash
# Scenario 7: upgrading both packages does not register again, and does not
# re-enable an agent the admin disabled. The vendor's scriptlet restarts the
# running agent; it comes back with the same agent ID.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

expected=$(cat /var/tmp/expected-agent-id)
systemctl disable --quiet fake-edr.service || { fail "systemctl disable fake-edr"; exit 1; }
cursor=$(journal_cursor)
if out=$(dnf_only register-with-systemd upgrade fake-edr fake-edr-register 2>&1); then
    ok "dnf upgraded both packages"
else
    fail "dnf upgrade:"
    printf '%s\n' "$out" >&2
    exit 1
fi
if rpm -q fake-edr-1.0.0-2 >/dev/null && rpm -q fake-edr-register | grep -q -- '-1.0.0-2\.'; then
    ok "release 2 of both is installed"
else
    fail "installed: $(rpm -q fake-edr fake-edr-register | tr '\n' ' ')"
    rc=1
fi
check expect_enabled fake-edr.service disabled
systemctl enable --quiet fake-edr.service # as before, for the removal test
check wait_for "the agent is active" has_state fake-edr.service active
check wait_for "the agent reports agent ID $expected" status_is ".agent_id == \"$expected\" and .registered == true"
check expect_prop fake-edr-register.service ActiveState active
events=$(register_events_since "$cursor" | tr '\n' ' ')
if [[ -z $events ]]; then ok "journal: no registration event during the upgrade"; else fail "journal during the upgrade: $events"; rc=1; fi
exit "$rc"
