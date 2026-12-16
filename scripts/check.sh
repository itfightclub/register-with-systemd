#!/bin/bash
# Every static check, the same locally and in CI. Starts no units.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

failed=0
run() { # LABEL COMMAND...
    local label=$1
    shift
    echo "== $label"
    "$@" || { echo "FAIL $label" >&2; failed=1; }
}

# Shell scripts are found by name or, like the agent, by their first line.
mapfile -t scripts < <(
    { find . -path ./.git -prune -o -type f -name '*.sh' -print
      find . -path ./.git -prune -o -type f -exec grep -lIm1 -E '^#!.*\b(ba)?sh\b' {} +
    } | sort -u)
run "shellcheck (${#scripts[@]} files)" shellcheck -x -P SCRIPTDIR "${scripts[@]}"
run "actionlint" actionlint .github/workflows/*.yml
run "no GitHub tokens in the repo" scripts/check-no-tokens.sh
run "verify-units self-test" scripts/test-verify-units.sh

shopt -s nullglob
examples=(examples/*/)
if ((${#examples[@]})); then
    run "systemd-analyze verify" scripts/verify-units.sh "${examples[@]}"
    run "security score of the hardened unit" examples/05-hardening/scores.sh 1.0
else
    echo "== systemd-analyze verify: no examples yet"
fi

if ((failed)); then echo "checks FAILED" >&2; else echo "all checks passed"; fi
exit "$failed"
