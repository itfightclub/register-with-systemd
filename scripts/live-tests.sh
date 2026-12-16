#!/bin/bash
# Runs INSIDE a booted AlmaLinux init container, started by run-live.sh.
# Proves systemd works there, verifies the units, then runs each example's test.sh.
#
# Usage: live-tests.sh [EXAMPLE-DIRECTORY/...]   (default: all of them)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [[ $(cat /proc/1/comm) != systemd || ${ALLOW_LIVE_TESTS:-} != yes ]]; then
    echo "refusing to run: needs systemd as PID 1 and ALLOW_LIVE_TESTS=yes" >&2
    exit 77
fi

# shellcheck source=/dev/null
(. /etc/os-release && echo "$PRETTY_NAME")
systemctl --version | head -n 1

echo "== smoke test: start a unit and read its output from the journal"
smoke="smoke-test.service"
marker="smoke-$RANDOM-$RANDOM"
cleanup() {
    rm -f "/run/systemd/system/$smoke"
    systemctl daemon-reload
}
trap cleanup EXIT
mkdir -p /run/systemd/system
printf '[Service]\nType=oneshot\nExecStart=/usr/bin/echo %s\n' "$marker" >"/run/systemd/system/$smoke"
systemctl daemon-reload
systemctl start "$smoke"
for _ in {1..20}; do
    if journalctl --no-pager -o cat -u "$smoke" | grep -qx "$marker"; then found=yes; break; fi
    sleep 0.5
done
[[ ${found:-} == yes ]] || { echo "FAIL: $marker never reached the journal" >&2; exit 1; }
echo "ok   smoke test"

echo "== verify-units self-test with this release's systemd"
scripts/test-verify-units.sh

shopt -s nullglob
examples=("$@")
(($#)) || examples=(examples/*/)
if ((${#examples[@]} == 0)); then
    echo "no examples yet"
    exit 0
fi
scripts/verify-units.sh "${examples[@]}"

failed=()
for dir in "${examples[@]}"; do
    if [[ -e ${dir}build.sh && -z ${RPM_DIR:-} ]]; then
        if (($#)); then echo "FAIL: RPM_DIR is not set" >&2; exit 1; fi
        echo "== SKIPPED ${dir}test.sh: it needs packages, so the rpm job runs it"
        continue
    fi
    echo "== ${dir}test.sh"
    if "${dir}test.sh"; then echo "ok   $dir"; else failed+=("$dir"); fi
done
if ((${#failed[@]})); then
    echo "FAILED: ${failed[*]}" >&2
    exit 1
fi
