#!/bin/bash
# Scenario 13: on a machine where systemd is installed but not running (an
# image build, a plain container), installing fake-edr-register only enables
# the units and says so; nothing registers. The agent run by hand reports
# that systemd is not running, and fake-edrctl control refuses with 69.
#
# The "systemctl not found" branch of %post cannot be reached through dnf:
# fake-edr requires systemd.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_no_systemd
rc=0
check() { "$@" || rc=1; }

use_repo register-with-systemd good
# All repositories: systemd itself comes from the release's own.
if out=$(dnf -y install 'fake-edr-register-1.0.0-1.*' 2>&1); then
    ok "dnf installed fake-edr-register"
else
    fail "dnf install fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
if [[ $out == *"systemd is not running: registration will happen at first boot"* ]]; then
    ok "the install says registration will happen at first boot"
else
    fail "the install did not say registration will happen at first boot:"
    printf '%s\n' "$out" >&2
    rc=1
fi
for unit in fake-edr-register.service fake-edr.service; do
    if [[ -L /etc/systemd/system/multi-user.target.wants/$unit ]]; then ok "$unit is enabled"; else fail "$unit is not enabled"; rc=1; fi
done
for path in /var/lib/fake-edr-register/registered /var/lib/fake-edr/registration.json; do
    if [[ -e $path ]]; then fail "$path exists: something registered"; rc=1; else ok "no $path"; fi
done

code=0
out=$(fake-edrctl control start 2>&1) || code=$?
if ((code == 69)); then ok "fake-edrctl control start exits 69"; else fail "fake-edrctl control start exited $code: $out"; rc=1; fi

/opt/fake-edr/bin/fake-edr run >/var/tmp/fake-edr.log 2>&1 &
agent=$!
check wait_for "the agent run by hand answers" status_json
check wait_for "it reports systemd not booted and registered=false" \
    status_is '.systemd.booted == false and .systemd.error == "not running on a systemd system" and .registered == false'
kill "$agent" 2>/dev/null
wait "$agent" 2>/dev/null
exit "$rc"
