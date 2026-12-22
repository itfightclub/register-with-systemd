#!/bin/bash
# Build and sign the packages, boot an AlmaLinux init container with podman,
# and run the live tests in it, with a reboot in the middle.
# Meant for the GitHub runner; the dev container has no podman.
#
# Usage: run-live.sh 8|9|10
#
# The packages are always built once, on AlmaLinux 9, the way a vendor ships
# one package for every release. The tests then run on the release given.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

case ${1:-} in
    8 | 9 | 10) release=$1 ;;
    *) echo "usage: ${0##*/} 8|9|10" >&2; exit 64 ;;
esac
name=live-el$release
artifacts=$(mktemp -d)

diagnose() {
    echo "== failed units"
    sudo podman exec "$name" systemctl --no-pager --failed || true
    echo "== journal"
    sudo podman exec "$name" journalctl --no-pager -n 200 || true
}
finish() {
    local rc=$?
    if ((rc != 0)); then diagnose; fi
    sudo podman rm -f "$name" >/dev/null 2>&1 || true
    sudo rm -rf "$artifacts"
    exit "$rc"
}
trap finish EXIT

# "degraded" is normal in a container: some hardware-related units cannot start.
wait_for_boot() {
    local state=unknown
    for _ in {1..90}; do
        state=$(sudo podman exec "$name" systemctl is-system-running 2>/dev/null || true)
        [[ $state == running || $state == degraded ]] && break
        sleep 1
    done
    echo "systemd state after boot: ${state:-none}"
    if [[ $state != running && $state != degraded ]]; then
        echo "FAIL: systemd did not finish booting on EL$release" >&2
        return 1
    fi
}

echo "== build and sign the packages (AlmaLinux 9)"
# A separate container, so the tested one has no build tools and never sees the private key.
sudo podman run --rm -v "$PWD:/repo:ro" -v "$artifacts:/out" quay.io/almalinuxorg/almalinux:9 bash -c '
    dnf -y -q install golang rpm-build rpm-sign gnupg2 createrepo_c systemd-rpm-macros >/dev/null &&
    /repo/scripts/build-rpms.sh /out && /repo/scripts/sign-and-publish.sh /out'

echo "== boot AlmaLinux $release"
# Privileged, because systemd needs mounts and namespaces. Use only on a
# throwaway machine such as a CI runner.
sudo podman run -d --name "$name" --privileged --systemd=always \
    -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" \
    "quay.io/almalinuxorg/$release-init" >/dev/null
wait_for_boot

# Test-only tools, from the release's own repositories. The others are
# expected in the init images; say so plainly if one is missing.
sudo podman exec "$name" dnf -y -q install jq >/dev/null
for tool in curl find jq; do
    if ! sudo podman exec "$name" sh -c "command -v $tool" >/dev/null; then
        echo "FAIL: $tool is missing in the AlmaLinux $release init image" >&2
        exit 1
    fi
done

sudo podman exec -e ALLOW_LIVE_TESTS=yes "$name" /repo/scripts/live-tests.sh before

echo "== reboot"
sudo podman restart "$name" >/dev/null
wait_for_boot

sudo podman exec -e ALLOW_LIVE_TESTS=yes "$name" /repo/scripts/live-tests.sh after
