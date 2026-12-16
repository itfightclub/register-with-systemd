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

# Chapter 7 packages the unit of chapter 5. Only the program's path may differ.
# shellcheck disable=SC2317 # called through run
same_unit() {
    diff <(sed 's|/usr/local/libexec/|/usr/libexec/|' examples/05-hardening/heartbeat-agent.service) \
        examples/07-rpm-packaging/heartbeat-agent.service
}
# rpmlint exits 0 on warnings, which is what we want: only errors fail.
# shellcheck disable=SC2317 # called through run
check_package() {
    local out rc=0
    out=$(mktemp -d)
    { examples/07-rpm-packaging/build-test-packages.sh "$out" &&
        rpmlint examples/07-rpm-packaging/heartbeat-agent.spec "$out"/v1/*.rpm; } || rc=1
    rm -rf "$out"
    return "$rc"
}

shopt -s nullglob
examples=(examples/*/)
if ((${#examples[@]})); then
    run "systemd-analyze verify" scripts/verify-units.sh "${examples[@]}"
    run "security score of the hardened unit" examples/05-hardening/scores.sh 1.0
    run "packaged unit matches chapter 5" same_unit
    run "build the RPM and lint it" check_package
else
    echo "== systemd-analyze verify: no examples yet"
fi

if ((failed)); then echo "checks FAILED" >&2; else echo "all checks passed"; fi
exit "$failed"
