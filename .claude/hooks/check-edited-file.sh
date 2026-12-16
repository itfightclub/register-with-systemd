#!/bin/bash
# PostToolUse hook: lint the file Claude just edited.
# Exit status 2 sends the messages back to Claude so it can fix them.
set -uo pipefail

file=$(python3 -I -c 'import json, sys; print(json.load(sys.stdin).get("tool_input", {}).get("file_path", ""))') || {
    echo "could not read the hook input" >&2
    exit 2
}
[[ -f $file ]] || exit 0
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
[[ $file == "$repo"/* ]] || exit 0

case $file in
    *.service | *.socket | *.timer | *.target | *.path | *.mount | *.slice | *.d/*.conf)
        check=("$repo/scripts/verify-units.sh" "$file") ;;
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
