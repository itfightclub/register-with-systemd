#!/bin/bash
# Scenarios 0b and 2a: installing only fake-edr-register pulls in fake-edr,
# enables both units, and registers at once, without starting the agent.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

use_repo register-with-systemd good
if out=$(dnf_only register-with-systemd install 'fake-edr-register-1.0.0-1.*' 2>&1); then
    ok "dnf installed fake-edr-register"
else
    fail "dnf install fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
if rpm -q fake-edr >/dev/null; then ok "fake-edr was pulled in as a dependency"; else fail "fake-edr is not installed"; exit 1; fi
if rpm -q --whatrequires fake-edr | grep -q '^fake-edr-register-'; then
    ok "fake-edr-register requires fake-edr"
else
    fail "nothing installed requires fake-edr"
    rc=1
fi

check wait_for "the marker is written" test -s /var/lib/fake-edr-register/registered
check wait_for "the registration service finished" has_state fake-edr-register.service active
check expect_prop fake-edr-register.service Result success
check expect_enabled fake-edr-register.service enabled
check expect_enabled fake-edr.service enabled
check expect_prop fake-edr.service ActiveState inactive
if status_json >/dev/null; then fail "the agent answers on $status_url: installing the companion started it"; rc=1; else ok "the agent was not started"; fi

id=$(agent_id)
if [[ -n $id ]] && grep -qx "agent_id=$id" /var/lib/fake-edr-register/registered; then
    ok "fake-edr's state and the marker hold the same agent ID"
else
    fail "agent ID mismatch: state '${id}', marker: $(grep agent_id /var/lib/fake-edr-register/registered)"
    rc=1
fi
if [[ -n $(journalctl --no-pager -q SYSLOG_IDENTIFIER=fake-edr-register FAKE_EDR_REGISTER_EVENT=registered) ]]; then ok "journal: registered"; else fail "no 'registered' event in the journal"; rc=1; fi
printf '%s\n' "$id" >/var/tmp/expected-agent-id

if [[ $(prop fake-edr.service DropInPaths) == *"/etc/systemd/system/fake-edr.service.d/10-fake-edr-register.conf"* ]]; then
    ok "fake-edr.service has the drop-in"
else
    fail "fake-edr.service DropInPaths: $(prop fake-edr.service DropInPaths)"
    rc=1
fi
if [[ " $(prop fake-edr.service Requires) " == *" fake-edr-register.service "* ]]; then
    ok "fake-edr.service requires fake-edr-register.service"
else
    fail "fake-edr.service Requires: $(prop fake-edr.service Requires)"
    rc=1
fi
if [[ " $(prop fake-edr.service After) " == *" fake-edr-register.service "* ]]; then
    ok "fake-edr.service is ordered after fake-edr-register.service"
else
    fail "fake-edr.service After: $(prop fake-edr.service After)"
    rc=1
fi
if out=$(rpm -V fake-edr 2>&1); then ok "rpm -V fake-edr is clean"; else fail "rpm -V fake-edr: $out"; rc=1; fi
exit "$rc"
