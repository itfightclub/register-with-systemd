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

# Shell scripts are found by name or by their first line.
mapfile -t scripts < <(
    { find . -path ./.git -prune -o -type f -name '*.sh' -print
      find . -path ./.git -prune -o -type f -exec grep -lIm1 -E '^#!.*\b(ba)?sh\b' {} +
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

run "shellcheck (${#scripts[@]} files)" shellcheck -x -P SCRIPTDIR "${scripts[@]}"
run "actionlint" actionlint
run "text files use LF line endings" lf_only
run "scripts are executable in git" scripts_executable
run "no secrets in the repo" scripts/check-no-secrets.sh
run "secrets check self-test" scripts/test-check-no-secrets.sh
run "verify-units self-test" scripts/test-verify-units.sh

mapfile -t unit_dirs < <(find . -path ./.git -prune -o -type f -regextype posix-extended \
    -regex '.*\.(service|socket|timer|target|path|mount|slice)|.*\.d/.*\.conf' -print |
    sed -E 's|/[^/]+\.d/[^/]+$||; s|/[^/]+$||' | sort -u)
if ((${#unit_dirs[@]})); then
    run "systemd units, strict" scripts/verify-units.sh "${unit_dirs[@]}"
else
    skip "systemd units, strict" "no units yet"
fi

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
else
    skip "rpmlint specs" "no specs yet"
fi

if ((failed)); then echo "checks FAILED" >&2; else echo "all checks passed"; fi
exit "$failed"
