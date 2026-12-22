#!/bin/bash
# Fail if any file looks like it holds a GitHub token or a private key.
# Prints file names only, so a leaked secret is not repeated in a CI log.
# The demo registration token is fake on purpose and is not matched here.
#
# Usage: check-no-secrets.sh [DIRECTORY]   (default: the repo)
set -euo pipefail

dir=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}

# The patterns are written so that this file does not match itself.
patterns=(
    'gh[pousr]_[A-Za-z0-9]{30,}'
    'github_pat_[A-Za-z0-9_]{30,}'
    '-----BEGIN [A-Z ]*PRIVATE[ ]KEY( BLOCK)?-----'
)
args=()
for p in "${patterns[@]}"; do args+=(-e "$p"); done

rc=0
found=$(grep -rlIE --exclude-dir=.git "${args[@]}" "$dir") || rc=$?
case $rc in
    0) printf 'possible secret in:\n%s\n' "$found" >&2; exit 1 ;;
    1) exit 0 ;;                # grep found nothing
    *) exit "$rc" ;;            # grep itself failed
esac
