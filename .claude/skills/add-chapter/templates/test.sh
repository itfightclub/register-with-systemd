#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

unit=CHANGE-ME.service

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$unit"
    fi
    systemctl stop "$unit" 2>/dev/null || true
    rm -f "/etc/systemd/system/$unit"
    systemctl daemon-reload
    exit "$rc"
}
trap cleanup EXIT

install -m 0644 "$unit" /etc/systemd/system/
systemctl daemon-reload
systemctl start "$unit"
wait_for "$unit is active" systemctl is-active --quiet "$unit"

# Add one assertion for each thing the plan says this chapter proves.
