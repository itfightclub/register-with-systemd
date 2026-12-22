#!/bin/bash
# Scenario 8: the vendor package is untouched. After the agent has run,
# rpm -V reports nothing, and the installed package and the repository's
# file carry a valid signature from the key the build used.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

out=$(rpm -V fake-edr 2>&1)
code=$?
if [[ $code == 0 && -z $out ]]; then
    ok "rpm -V fake-edr reports nothing"
else
    fail "rpm -V fake-edr (exit $code):"
    printf '%s\n' "$out" >&2
    rc=1
fi

keyid=$(tr '[:upper:]' '[:lower:]' <"$artifacts/keyid")
sig=$(rpm -q --qf '%{RSAHEADER:pgpsig}' fake-edr)
if [[ ${sig,,} == *"key id $keyid"* ]]; then
    ok "installed fake-edr is signed: $sig"
else
    fail "installed fake-edr signature is '$sig', expected key $keyid"
    rc=1
fi

file=$(ls "$artifacts"/repo/good/fake-edr-1.0.0-1.*.rpm)
out=$(rpm -K "$file" 2>&1)
if [[ $out == *"digests signatures OK"* ]]; then
    ok "rpm -K: digests signatures OK"
else
    fail "rpm -K: $out"
    rc=1
fi
exit "$rc"
