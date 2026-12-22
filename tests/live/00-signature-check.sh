#!/bin/bash
# Scenario 0: the signature check is real. dnf refuses an unsigned and a
# tampered fake-edr from repositories whose metadata is validly signed, then
# installs the signed package from the good repository.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
# shellcheck source=../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

refused() { # VARIANT REGEX-THE-REFUSAL-MUST-MATCH
    local id=rws-$1 out
    use_repo "$id" "$1"
    if out=$(dnf_only "$id" install fake-edr 2>&1); then
        fail "dnf installed fake-edr from the $1 repository"
        rpm -e fake-edr >/dev/null 2>&1
        rm -f "/etc/yum.repos.d/$id.repo"
        return 1
    fi
    rm -f "/etc/yum.repos.d/$id.repo"
    if rpm -q fake-edr >/dev/null 2>&1; then
        fail "fake-edr is installed after the $1 repository was refused"
        return 1
    fi
    # Refused for the right reason, not because the repository was broken.
    if ! grep -qiE "$2" <<<"$out"; then
        fail "the $1 package was refused, but not for its signature:"
        printf '%s\n' "$out" >&2
        return 1
    fi
    ok "dnf refused the $1 package: $(grep -iE "$2" <<<"$out" | head -n 1)"
}

refused unsigned 'not signed' || rc=1
refused tampered 'GPG check FAILED|BAD|does not verify|digest|signature' || rc=1

cp tests/fixtures/register-with-systemd.repo /etc/yum.repos.d/
if out=$(dnf_only register-with-systemd install fake-edr-1.0.0-1 2>&1); then
    ok "dnf installed the signed fake-edr-1.0.0-1"
else
    fail "dnf did not install the signed package:"
    printf '%s\n' "$out" >&2
    rc=1
fi
rpm -q fake-edr-1.0.0-1 >/dev/null || { fail "fake-edr-1.0.0-1 is not installed"; rc=1; }
exit "$rc"
