#!/bin/bash
# Every static check, the same locally and in CI. Starts no units.
# Checks for parts that do not exist yet (Go code, units, specs) are skipped
# and say so.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

failed=0
run() { # LABEL COMMAND...
    local label=$1
    shift
    echo "== $label"
    "$@" || { echo "FAIL $label" >&2; failed=1; }
}
skip() { echo "== $1: skipped, $2"; }
# CI mounts the checkout read-only and owned by another user.
# shellcheck disable=SC2317 # called from functions run through run
g() { git -c safe.directory='*' "$@"; }

# Shell scripts are found by name or by a shell #! on their first line only,
# so a #! inside a document or an RPM scriptlet does not count.
mapfile -t scripts < <(
    { find . -path ./.git -prune -o -type f -name '*.sh' -print
      find . -path ./.git -prune -o -type f -exec \
          awk 'FNR == 1 { if (/^#!.*[\/ ](ba)?sh([ \t]|$)/) print FILENAME; nextfile }' {} +
    } | sed 's|^\./||' | sort -u)

# The working tree is a Windows mount, so modes and line endings need checking.
# shellcheck disable=SC2317 # called through run
lf_only() {
    local bad
    bad=$(g ls-files --eol | awk '$1 == "i/crlf" || $2 == "w/crlf" { print $NF }')
    [[ -z $bad ]] || { printf 'CRLF line endings in:\n%s\n' "$bad"; return 1; }
}
# shellcheck disable=SC2317 # called through run
scripts_executable() {
    local file mode bad=()
    for file in "${scripts[@]}"; do
        [[ $file == scripts/live-lib.sh ]] && continue # sourced, never run
        mode=$(g ls-files -s -- "$file" | cut -d' ' -f1)
        [[ -z $mode || $mode == 100755 ]] || bad+=("$file")
    done
    ((${#bad[@]} == 0)) || { printf 'not executable in git (use git add --chmod=+x):\n'; printf '  %s\n' "${bad[@]}"; return 1; }
}
# fake-edr stands in for a vendor package: it must not know about our package.
# shellcheck disable=SC2317 # called through run
vendor_boundary() {
    local hits
    hits=$(grep -rlI -e 'fake-edr-register' fake-edr) || true
    [[ -z $hits ]] || { printf 'fake-edr/ must not refer to fake-edr-register:\n%s\n' "$hits"; return 1; }
}
# shellcheck disable=SC2317 # called through run
go_checks() {
    local unformatted
    unformatted=$(gofmt -l fake-edr)
    [[ -z $unformatted ]] || { printf 'not gofmt-formatted:\n%s\n' "$unformatted"; return 1; }
    (cd fake-edr && GOTOOLCHAIN=local go vet ./... && GOTOOLCHAIN=local go test ./... && golangci-lint run ./...)
}
# Build the packages the way CI does, then lint the results. A package's
# deliberate exceptions live in NAME.rpmlintrc next to its spec, with reasons.
# shellcheck disable=SC2317 # called through run
build_and_lint() {
    local out rc=0 rpm name rcfile
    out=$(mktemp -d)
    if scripts/build-rpms.sh all "$out" >"$out/build.log" 2>&1; then
        for rpm in "$out"/rpms/*.rpm; do
            # Release 2 differs only in release. A dist tag may follow: 1.el9.
            [[ $(rpm -qp --qf '%{RELEASE}' "$rpm") =~ ^1(\.|$) ]] || continue
            name=$(rpm -qp --qf '%{NAME}' "$rpm")
            rcfile=$(find . -path ./.git -prune -o -name "$name.rpmlintrc" -print -quit)
            rpmlint ${rcfile:+-f "$rcfile"} "$rpm" || rc=1
        done
    else
        cat "$out/build.log"
        rc=1
    fi
    rm -rf "$out"
    return "$rc"
}

run "shellcheck (${#scripts[@]} files)" shellcheck -x -P SCRIPTDIR "${scripts[@]}"
run "actionlint" actionlint
run "text files use LF line endings" lf_only
run "scripts are executable in git" scripts_executable
run "no secrets in the repo" scripts/check-no-secrets.sh
run "secrets check self-test" scripts/test-check-no-secrets.sh
run "verify-units self-test" scripts/test-verify-units.sh
if ((EUID == 0)) || sudo -n true 2>/dev/null; then
    run "fake-edr-register script tests" scripts/test-fake-edr-register.sh
elif [[ ${REQUIRE_SCRIPT_TESTS:-} == yes ]]; then # set in CI, so they never go missing there
    run "fake-edr-register script tests" sh -c 'echo "not root and no password-less sudo, but REQUIRE_SCRIPT_TESTS=yes" >&2; exit 1'
else
    skip "fake-edr-register script tests" "they need root or password-less sudo"
fi

# verify-units.sh finds the directories itself; its self-test covers that.
run "systemd units, strict" scripts/verify-units.sh --all

if [[ -f fake-edr/go.mod ]]; then
    run "Go: gofmt, go vet, go test, golangci-lint" go_checks
else
    skip "Go checks" "no fake-edr/go.mod yet"
fi

if [[ -d fake-edr ]]; then
    run "vendor boundary" vendor_boundary
else
    skip "vendor boundary" "no fake-edr/ yet"
fi

mapfile -t specs < <(find . -path ./.git -prune -o -type f -name '*.spec' -print)
if ((${#specs[@]})); then
    # rpmlint exits 0 on warnings, which is what we want: only errors fail.
    run "rpmlint specs" rpmlint "${specs[@]}"
    run "build the RPMs and lint them" build_and_lint
else
    skip "rpmlint specs" "no specs yet"
fi

if ((failed)); then echo "checks FAILED" >&2; else echo "all checks passed"; fi
exit "$failed"
