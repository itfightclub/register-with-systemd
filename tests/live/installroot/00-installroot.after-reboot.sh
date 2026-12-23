#!/bin/bash
# Scenario 11b after the reboot: the host's boot still knows nothing of the
# packages installed into the image root.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

units=$(systemctl list-units --all --no-legend --plain 'fake-edr*' 2>&1)
if [[ -z $units ]]; then ok "the host's systemd knows no fake-edr unit"; else fail "the host's systemd has: $units"; rc=1; fi
if ! entries=$(register_entries_since "$(cat "$reboot_cursor_file")"); then
    fail "could not read the host's journal since the reboot"
    rc=1
elif [[ -n $entries ]]; then
    fail "the registration script ran at the host's boot"
    rc=1
else
    ok "the registration script did not run at the host's boot"
fi
if status_json >/dev/null; then fail "an agent answers on $status_url on the host"; rc=1; else ok "no agent runs on the host"; fi
exit "$rc"
