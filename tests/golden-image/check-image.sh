#!/bin/bash
# Scenario 11, the image: run inside the golden image without systemd, by
# run-golden-image.sh. Installing during the build enabled both units and
# left no registration behind: no marker, no registration.json, no agent ID,
# and an empty machine ID.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
# shellcheck source=../../scripts/live-lib.sh
. scripts/live-lib.sh
require_no_systemd
rc=0

for pkg in fake-edr fake-edr-register; do
    if rpm -q "$pkg" >/dev/null; then ok "$pkg is installed"; else fail "$pkg is not installed"; rc=1; fi
done
for unit in fake-edr-register.service fake-edr.service; do
    # is-enabled reads the unit files; it works without a running systemd.
    got=$(systemctl is-enabled "$unit" 2>/dev/null || true)
    if [[ $got == enabled ]]; then ok "$unit is enabled"; else fail "$unit is-enabled: ${got:-nothing}"; rc=1; fi
    if [[ -L /etc/systemd/system/multi-user.target.wants/$unit ]]; then
        ok "$unit is wanted by multi-user.target"
    else
        fail "no /etc/systemd/system/multi-user.target.wants/$unit"
        rc=1
    fi
done

for file in /var/lib/fake-edr-register/registered /var/lib/fake-edr/registration.json; do
    if [[ -e $file ]]; then fail "$file exists: the image carries a registration"; rc=1; else ok "no $file"; fi
done
# Exit 1 with "not registered"; exit 1 alone can also be an error.
status_rc=0
out=$(fake-edrctl management status 2>&1) || status_rc=$?
if ((status_rc == 1)) && [[ $out == "not registered" ]]; then
    ok "fake-edrctl management status reports unregistered"
else
    fail "fake-edrctl management status exited $status_rc, not 1: $out"
    rc=1
fi
if [[ -f /etc/machine-id && ! -s /etc/machine-id ]]; then
    ok "/etc/machine-id is empty"
else
    fail "/etc/machine-id is missing or not empty: $(cat /etc/machine-id 2>&1)"
    rc=1
fi
if [[ $(stat -c '%U:%G %a' /etc/fake-edr-register/token) == "root:root 600" ]]; then
    ok "the token file is root:root 0600"
else
    fail "token file: $(stat -c '%U:%G %a' /etc/fake-edr-register/token)"
    rc=1
fi
if out=$(rpm -V fake-edr 2>&1); then ok "rpm -V fake-edr is clean"; else fail "rpm -V fake-edr: $out"; rc=1; fi
exit "$rc"
