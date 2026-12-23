#!/bin/bash
# Runs INSIDE a throwaway AlmaLinux container, started by run-live.sh.
#
# Usage: live-tests.sh preflight
#        live-tests.sh SUITE before|after
#   preflight  prove systemd and the journal work, and run the unit check
#              with this release's systemd
#   before     every tests/live/SUITE/NN-*.sh
#   after      (after a reboot) every tests/live/SUITE/NN-*.after-reboot.sh
#
# Each suite runs in a fresh container. The no-systemd suite runs in one
# without systemd, and has no reboot.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=live-lib.sh
. scripts/live-lib.sh

usage() {
    echo "usage: ${0##*/} preflight | SUITE before|after" >&2
    exit 64
}

preflight() {
    require_live_system
    # shellcheck source=/dev/null
    (. /etc/os-release && echo "$PRETTY_NAME")
    systemctl --version | head -n 1

    echo "== smoke test: start a unit and read its output from the journal"
    local smoke=smoke-test.service marker="smoke-$RANDOM-$RANDOM"
    mkdir -p /run/systemd/system
    printf '[Service]\nType=oneshot\nExecStart=/usr/bin/echo %s\n' "$marker" >"/run/systemd/system/$smoke"
    systemctl daemon-reload
    systemctl start "$smoke"
    wait_for "smoke test output in the journal" \
        sh -c "journalctl --no-pager -o cat -u $smoke | grep -qx $marker"
    rm -f "/run/systemd/system/$smoke"
    systemctl daemon-reload

    echo "== unit check self-test with this release's systemd"
    scripts/test-verify-units.sh
    echo "== the repo's units, strict, on this release"
    scripts/verify-units.sh --all
}

case ${1:-} in
    preflight)
        (($# == 1)) || usage
        preflight
        exit 0
        ;;
    "" | -*) usage ;;
esac
(($# == 2)) || usage
suite=$1
phase=$2
dir=tests/live/$suite
[[ -d $dir ]] || { echo "no such suite: $dir" >&2; exit 64; }
if [[ $suite == no-systemd ]]; then require_no_systemd; else require_live_system; fi

case $phase in
    before) mapfile -t tests < <(find "$dir" -maxdepth 1 -name '[0-9]*.sh' ! -name '*.after-reboot.sh' | sort) ;;
    after) mapfile -t tests < <(find "$dir" -maxdepth 1 -name '[0-9]*.after-reboot.sh' | sort) ;;
    *) usage ;;
esac

failed=()
for test in "${tests[@]}"; do
    echo "== $test"
    if "$test"; then echo "ok   $test"; else failed+=("$test"); fi
done
# The after-reboot tests look at the journal from here on: see live-lib.sh.
# (Only with systemd: the no-systemd suite has no journal and no reboot.)
if [[ $phase == before && $suite != no-systemd ]]; then journal_cursor >"$reboot_cursor_file"; fi
if ((${#failed[@]})); then
    printf 'FAILED (%s, %s reboot):\n' "$suite" "$phase" >&2
    printf '  %s\n' "${failed[@]}" >&2
    exit 1
fi
echo "all ${#tests[@]} tests passed ($suite, $phase reboot)"
