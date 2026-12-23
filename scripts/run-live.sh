#!/bin/bash
# Build and sign the packages, then run each live-test suite in a fresh
# AlmaLinux container: boot it, run the suite, reboot, run its after-reboot
# tests. Meant for the GitHub runner; the dev container has no podman.
#
# Usage: run-live.sh 8|9|10 [SUITE...]   (default: every tests/live/*/)
#
# build-test-repo.sh builds and signs the packages. The no-systemd suite runs
# in a plain container without systemd, and has no reboot. The golden image
# (scenario 11) has its own runner, run-golden-image.sh.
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

# shellcheck source=runner-lib.sh
. scripts/runner-lib.sh

name=live-el$release
artifacts=$(mktemp -d)
preflight_done=no

finish() {
    local rc=$?
    if ((rc != 0)); then diagnose "$name"; fi
    sudo podman rm -f "$name" >/dev/null 2>&1 || true
    sudo rm -rf "$artifacts"
    exit "$rc"
}
trap finish EXIT

in_suite() { # ARGS...   live-tests.sh in the running container
    sudo podman exec -e ALLOW_LIVE_TESTS=yes "$name" /repo/scripts/live-tests.sh "$@"
}

run_suite_with_systemd() { # SUITE
    # Privileged, because systemd needs mounts and namespaces. Use only on a
    # throwaway machine such as a CI runner.
    sudo podman run -d --name "$name" --privileged --systemd=always \
        -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" \
        "quay.io/almalinuxorg/$release-init" >/dev/null
    wait_for_boot "$name"
    add_test_tools "$name"
    if [[ $preflight_done == no ]]; then
        in_suite preflight
        preflight_done=yes
    fi
    in_suite "$1" before
    echo "== reboot"
    sudo podman restart "$name" >/dev/null
    wait_for_boot "$name"
    in_suite "$1" after
}

run_suite_without_systemd() { # SUITE
    sudo podman run -d --name "$name" \
        -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" \
        "quay.io/almalinuxorg/almalinux:$release" sleep infinity >/dev/null
    add_test_tools "$name"
    in_suite "$1" before
}

scripts/build-test-repo.sh "$release" "$artifacts"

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
