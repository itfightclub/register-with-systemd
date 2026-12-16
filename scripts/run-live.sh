#!/bin/bash
# Boot an AlmaLinux init container with podman and run live-tests.sh in it.
# Meant for the GitHub runner; the dev container has no podman.
#
# Usage: run-live.sh 8|9|10
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

case ${1:-} in
    8 | 9 | 10) release=$1 ;;
    *) echo "usage: ${0##*/} 8|9|10" >&2; exit 64 ;;
esac
name=live-el$release

diagnose() {
    echo "== failed units"
    sudo podman exec "$name" systemctl --no-pager --failed || true
    echo "== journal"
    sudo podman exec "$name" journalctl --no-pager -n 200 || true
    echo "== container output"
    sudo podman logs "$name" || true
}
finish() {
    local rc=$?
    if ((rc != 0)); then diagnose; fi
    sudo podman rm -f "$name" >/dev/null 2>&1 || true
    exit "$rc"
}
trap finish EXIT

# Privileged, because systemd needs mounts and namespaces to apply sandboxing.
# Use only on a throwaway machine such as a CI runner.
sudo podman run -d --name "$name" --privileged --systemd=always \
    -v "$PWD:/repo:ro" "quay.io/almalinuxorg/$release-init"

# "degraded" is normal in a container: some hardware-related units cannot start.
state=unknown
for _ in {1..60}; do
    state=$(sudo podman exec "$name" systemctl is-system-running 2>/dev/null || true)
    [[ $state == running || $state == degraded ]] && break
    sleep 1
done
echo "systemd state after boot: ${state:-none}"
if [[ $state != running && $state != degraded ]]; then
    echo "FAIL: systemd did not finish booting on EL$release" >&2
    exit 1
fi

# Also copy the hardening scores, the only tables in the output, to the job summary.
sudo podman exec -e ALLOW_LIVE_TESTS=yes "$name" /repo/scripts/live-tests.sh |
    tee >(grep '^|' >>"${GITHUB_STEP_SUMMARY:-/dev/null}")
