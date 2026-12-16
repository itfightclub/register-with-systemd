#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

if [[ $(cat /proc/1/comm) != systemd || ${ALLOW_LIVE_TESTS:-} != yes ]]; then
    echo "refusing to run: needs systemd as PID 1 and ALLOW_LIVE_TESTS=yes" >&2
    exit 77
fi

unit=CHANGE-ME.service

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        systemctl status --no-pager "$unit" || true
        journalctl --no-pager -n 50 -u "$unit" || true
    fi
    systemctl stop "$unit" 2>/dev/null || true
    rm -f "/etc/systemd/system/$unit"
    systemctl daemon-reload
    exit "$rc"
}
trap cleanup EXIT

wait_for() { # DESCRIPTION COMMAND...
    local what=$1
    shift
    for _ in {1..30}; do
        if "$@"; then echo "ok   $what"; return 0; fi
        sleep 0.5
    done
    echo "FAIL $what" >&2
    return 1
}

install -m 0644 "$unit" /etc/systemd/system/
systemctl daemon-reload
systemctl start "$unit"
wait_for "$unit is active" systemctl is-active --quiet "$unit"

# Add one assertion for each thing the plan says this chapter proves.
