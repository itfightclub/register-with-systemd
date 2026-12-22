#!/bin/bash
# Scenario 9: removing fake-edr-register leaves the agent running and
# registered, and removes the drop-in, the marker and the token.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

expected=$(cat /var/tmp/expected-agent-id)
pid=$(prop fake-edr.service MainPID)
if out=$(dnf -y remove fake-edr-register 2>&1); then
    ok "dnf removed fake-edr-register"
else
    fail "dnf remove fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
if rpm -q fake-edr >/dev/null; then ok "fake-edr is still installed"; else fail "removing the companion removed fake-edr"; exit 1; fi
check expect_prop fake-edr.service MainPID "$pid"
check expect_prop fake-edr-register.service ActiveState inactive
check wait_for "the agent still reports agent ID $expected" status_is ".agent_id == \"$expected\" and .registered == true"
check expect_prop fake-edr.service DropInPaths ""
if [[ " $(prop fake-edr.service Requires) " != *" fake-edr-register.service "* ]]; then
    ok "fake-edr.service no longer requires fake-edr-register.service"
else
    fail "fake-edr.service still requires fake-edr-register.service"
    rc=1
fi
check expect_enabled fake-edr.service enabled
for path in /etc/systemd/system/fake-edr.service.d/10-fake-edr-register.conf \
    /var/lib/fake-edr-register/registered /etc/fake-edr-register/token /usr/lib/systemd/system/fake-edr-register.service; do
    if [[ -e $path ]]; then fail "$path is still there"; rc=1; else ok "$path is gone"; fi
done
if out=$(rpm -V fake-edr 2>&1); then ok "rpm -V fake-edr is clean"; else fail "rpm -V fake-edr: $out"; rc=1; fi
exit "$rc"
