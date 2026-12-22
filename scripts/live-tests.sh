#!/bin/bash
# Runs INSIDE a booted AlmaLinux init container, started by run-live.sh.
#
# Usage: live-tests.sh before|after
#   before: prove systemd and the journal work, run the unit check on this
#           release, then every tests/live/NN-*.sh
#   after:  (after a reboot) every tests/live/NN-*.after-reboot.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=live-lib.sh
. scripts/live-lib.sh
require_live_system

phase=${1:-}
case $phase in
    before)
        # shellcheck source=/dev/null
        (. /etc/os-release && echo "$PRETTY_NAME")
        systemctl --version | head -n 1

        echo "== smoke test: start a unit and read its output from the journal"
        smoke="smoke-test.service"
        marker="smoke-$RANDOM-$RANDOM"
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

        mapfile -t tests < <(find tests/live -maxdepth 1 -name '[0-9]*.sh' ! -name '*.after-reboot.sh' | sort)
        ;;
    after)
        mapfile -t tests < <(find tests/live -maxdepth 1 -name '[0-9]*.after-reboot.sh' | sort)
        ;;
    *)
        echo "usage: ${0##*/} before|after" >&2
        exit 64
        ;;
esac

failed=()
for test in "${tests[@]}"; do
    echo "== $test"
    if "$test"; then echo "ok   $test"; else failed+=("$test"); fi
done
if ((${#failed[@]})); then
    printf 'FAILED (%s reboot):\n' "$phase" >&2
    printf '  %s\n' "${failed[@]}" >&2
    exit 1
fi
echo "all ${#tests[@]} tests passed ($phase reboot)"
