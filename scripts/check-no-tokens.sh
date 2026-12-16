#!/bin/bash
# Fail if any file in the repo looks like it contains a GitHub token.
# Prints file names only, so a leaked token is not repeated in a CI log.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

pattern='gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}'
rc=0
found=$(grep -rlIE --exclude-dir=.git "$pattern" .) || rc=$?
case $rc in
    0) printf 'possible GitHub token in:\n%s\n' "$found" >&2; exit 1 ;;
    1) exit 0 ;;                # grep found nothing
    *) exit "$rc" ;;            # grep itself failed
esac
