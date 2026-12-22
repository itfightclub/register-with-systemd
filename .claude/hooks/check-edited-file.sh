#!/bin/bash
# PostToolUse hook: check the file Claude just edited or wrote.
# Exit status 2 sends the messages back to Claude so it can fix them.
set -uo pipefail

file=$(jq -r '.tool_input.file_path // empty') || {
    echo "could not read the hook input" >&2
    exit 2
}
[[ -n $file && -f $file ]] || exit 0
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
[[ $file == "$repo"/* ]] || exit 0

# go vet needs the module, so run it from the nearest go.mod.
go_check() { # FILE
    local unformatted dir mod
    unformatted=$(gofmt -l "$1") || return 1
    [[ -z $unformatted ]] || { echo "not gofmt-formatted; run gofmt -w $1"; return 1; }
    dir=$(dirname "$1")
    mod=$dir
    while [[ $mod != "$repo" && ! -f $mod/go.mod ]]; do mod=$(dirname "$mod"); done
    [[ -f $mod/go.mod ]] || return 0
    (cd "$mod" && GOTOOLCHAIN=local go vet "./${dir#"$mod"}")
}

case $file in
    *.service | *.socket | *.timer | *.target | *.path | *.mount | *.slice | *.d/*.conf)
        check=("$repo/scripts/verify-units.sh" "$file") ;;
    *.go)
        check=(go_check "$file") ;;
    *.spec)
        check=(rpmlint "$file") ;;
    *.yml | *.yaml)
        [[ $file == "$repo"/.github/workflows/* ]] || exit 0
        check=(actionlint "$file") ;;
    *)
        head -n 1 "$file" | grep -qE '^#!.*\b(ba)?sh\b' || [[ $file == *.sh ]] || exit 0
        check=(shellcheck -x -P SCRIPTDIR "$file") ;;
esac

if ! output=$("${check[@]}" 2>&1); then
    printf '%s failed for %s\n%s\n' "${check[0]##*/}" "$file" "$output" >&2
    exit 2
fi
