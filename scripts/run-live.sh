#!/bin/bash
# Build and sign the packages, then run each live-test suite in a fresh
# AlmaLinux container: boot it, run the suite, reboot, run its after-reboot
# tests. Meant for the GitHub runner; the dev container has no podman.
#
# Usage: run-live.sh 8|9|10 [SUITE...]   (default: every tests/live/*/)
#
# fake-edr is built once, on AlmaLinux 9, the way a vendor ships one package
# for every release. fake-edr-register is built on the release under test,
# so its systemd macros match. The no-systemd suite runs in a plain
# container without systemd, and has no reboot.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

case ${1:-} in
    8 | 9 | 10) release=$1 ;;
    *) echo "usage: ${0##*/} 8|9|10 [SUITE...]" >&2; exit 64 ;;
esac
shift
if (($#)); then
    suites=("$@")
else
    mapfile -t suites < <(find tests/live -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
fi
for suite in "${suites[@]}"; do
    [[ -d tests/live/$suite ]] || { echo "no such suite: tests/live/$suite" >&2; exit 64; }
done
# The vendor suite first: preflight runs in the first container with systemd.
mapfile -t suites < <(printf '%s\n' "${suites[@]}" | awk '$0 == "vendor" { print; next } { rest[++n] = $0 } END { for (i = 1; i <= n; i++) print rest[i] }')

name=live-el$release
artifacts=$(mktemp -d)
preflight_done=no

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

# A throwaway container per step, so the tested ones have no build tools and
# never see the private key.
in_container() { # IMAGE SCRIPT
    sudo podman run --rm -v "$PWD:/repo:ro" -v "$artifacts:/out" "$1" bash -c "$2"
}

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

# Test-only tools, from the release's own repositories. The others are
# expected in the images; say so plainly if one is missing.
add_test_tools() {
    sudo podman exec "$name" dnf -y -q install jq util-linux >/dev/null
    for tool in curl find flock jq; do
        if ! sudo podman exec "$name" sh -c "command -v $tool" >/dev/null; then
            echo "FAIL: $tool is missing in the AlmaLinux $release container" >&2
            exit 1
        fi
    done
}

in_suite() { # ARGS...   live-tests.sh in the running container
    sudo podman exec -e ALLOW_LIVE_TESTS=yes "$name" /repo/scripts/live-tests.sh "$@"
}

run_suite_with_systemd() { # SUITE
    # Privileged, because systemd needs mounts and namespaces. Use only on a
    # throwaway machine such as a CI runner.
    sudo podman run -d --name "$name" --privileged --systemd=always \
        -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" \
        "quay.io/almalinuxorg/$release-init" >/dev/null
    wait_for_boot
    add_test_tools
    if [[ $preflight_done == no ]]; then
        in_suite preflight
        preflight_done=yes
    fi
    in_suite "$1" before
    echo "== reboot"
    sudo podman restart "$name" >/dev/null
    wait_for_boot
    in_suite "$1" after
}

run_suite_without_systemd() { # SUITE
    sudo podman run -d --name "$name" \
        -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" \
        "quay.io/almalinuxorg/almalinux:$release" sleep infinity >/dev/null
    add_test_tools
    in_suite "$1" before
}

echo "== build fake-edr (AlmaLinux 9)"
in_container quay.io/almalinuxorg/almalinux:9 '
    dnf -y -q install golang rpm-build systemd-rpm-macros >/dev/null &&
    /repo/scripts/build-rpms.sh vendor /out'
echo "== build fake-edr-register (AlmaLinux $release)"
macros=systemd-rpm-macros
((release >= 9)) || macros=systemd # EL8 has the macros in systemd itself
in_container "quay.io/almalinuxorg/almalinux:$release" "
    dnf -y -q install rpm-build $macros >/dev/null &&
    /repo/scripts/build-rpms.sh register /out"
echo "== sign and publish (AlmaLinux 9)"
in_container quay.io/almalinuxorg/almalinux:9 '
    dnf -y -q install rpm-sign gnupg2 createrepo_c >/dev/null &&
    /repo/scripts/sign-and-publish.sh /out'

for suite in "${suites[@]}"; do
    echo "===== suite: $suite (AlmaLinux $release)"
    if [[ $suite == no-systemd ]]; then
        run_suite_without_systemd "$suite"
    else
        run_suite_with_systemd "$suite"
    fi
    sudo podman rm -f "$name" >/dev/null
done
echo "all suites passed on AlmaLinux $release: ${suites[*]}"
