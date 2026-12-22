#!/bin/bash
# Scenario 1, before the reboot: installing fake-edr neither enables nor
# starts it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

rpm -q fake-edr >/dev/null || { fail "fake-edr is not installed"; exit 1; }
expect_enabled fake-edr.service disabled || rc=1
expect_prop fake-edr.service ActiveState inactive || rc=1
if status_json >/dev/null; then
    fail "something answers on $status_url although the agent was never started"
    rc=1
else
    ok "nothing answers on $status_url"
fi
exit "$rc"
