#!/bin/bash
# Scenario 10: after registering, re-running, forcing, retrying, upgrading
# and removing, the token is nowhere in the journal, the logs or /status.
# Runs last.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

token=ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz # the demo token
if journalctl --no-pager -o export | grep -qaF -- "$token"; then
    fail "the token is in the journal"
    rc=1
else
    ok "the token is not in the journal"
fi
if grep -rqaF -- "$token" /var/log /run/log 2>/dev/null; then
    fail "the token is in a file under /var/log or /run/log: $(grep -rlaF -- "$token" /var/log /run/log 2>/dev/null | tr '\n' ' ')"
    rc=1
else
    ok "the token is not in /var/log or /run/log"
fi
if ! doc=$(status_json); then
    fail "the agent does not answer on $status_url"
    rc=1
elif [[ $doc == *"$token"* ]]; then
    fail "the token is in /status"
    rc=1
else
    ok "the token is not in /status"
fi
exit "$rc"
