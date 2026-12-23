#!/bin/bash
# Scenario 11: build a golden image the way an image pipeline would, then
# boot clones of it. Meant for the GitHub runner; the dev container has no
# podman.
#
# Usage: run-golden-image.sh 8|9|10
#
# 1. Build the image from AlmaLinux N-init, installing from the signed test
#    repository, and check it holds no registration (check-image.sh).
# 2. Boot two containers from it: each registers at first boot, with its
#    own machine ID and its own agent ID (check-first-boot.sh fresh).
# 3. Make a badly cleaned image from the first one, registered, with only the
#    machine ID cleared. A container booted from it detects the stale marker
#    and registers again with a new agent ID (check-first-boot.sh clone).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

case ${1:-} in
    8 | 9 | 10) release=$1 ;;
    *) echo "usage: ${0##*/} 8|9|10" >&2; exit 64 ;;
esac
# shellcheck source=runner-lib.sh
. scripts/runner-lib.sh

image=localhost/golden-el$release
stale_image=localhost/golden-el$release-stale
first=golden-el$release-a
second=golden-el$release-b
clone=golden-el$release-clone
scratch=golden-el$release-scratch
artifacts=$(mktemp -d)

finish() {
    local rc=$? name
    for name in "$first" "$second" "$clone"; do
        if ((rc != 0)) && sudo podman container exists "$name"; then diagnose "$name"; fi
        sudo podman rm -f "$name" >/dev/null 2>&1 || true
    done
    sudo podman rm -f "$scratch" >/dev/null 2>&1 || true
    sudo podman rmi -f "$image" "$stale_image" >/dev/null 2>&1 || true
    sudo rm -rf "$artifacts"
    exit "$rc"
}
trap finish EXIT

# Privileged, because systemd needs mounts and namespaces. Use only on a
# throwaway machine such as a CI runner.
# The image's dnf configuration names the test repository, and dnf fails on
# a repository it cannot read: mount it, as during the build.
boot() { # NAME IMAGE
    sudo podman run -d --name "$1" --privileged --systemd=always \
        -v "$PWD:/repo:ro" -v "$artifacts:/srv/register-with-systemd:ro" "$2" >/dev/null
    wait_for_boot "$1"
    add_test_tools "$1"
}
in_container() { # NAME COMMAND...
    sudo podman exec -e ALLOW_LIVE_TESTS=yes "$@"
}
read_in() { # NAME FILE KEY   a KEY=VALUE line of FILE in container NAME
    sudo podman exec "$1" sed -n "s/^$3=//p" "$2"
}

scripts/build-test-repo.sh "$release" "$artifacts"

echo "===== build the golden image (AlmaLinux $release)"
sudo podman build --build-arg "RELEASE=$release" \
    -v "$artifacts:/srv/register-with-systemd:ro" \
    -f tests/golden-image/Containerfile -t "$image" tests/fixtures
echo "== check the image, without booting it"
sudo podman run --rm -e ALLOW_LIVE_TESTS=yes -v "$PWD:/repo:ro" "$image" /repo/tests/golden-image/check-image.sh

echo "===== first boot of two containers from the image"
for name in "$first" "$second"; do
    boot "$name" "$image"
    echo "== $name"
    in_container "$name" /repo/tests/golden-image/check-first-boot.sh fresh
done
first_machine=$(sudo podman exec "$first" cat /etc/machine-id)
first_id=$(read_in "$first" /var/lib/fake-edr-register/registered agent_id)
second_machine=$(sudo podman exec "$second" cat /etc/machine-id)
second_id=$(read_in "$second" /var/lib/fake-edr-register/registered agent_id)
if [[ $first_machine == "$second_machine" ]]; then
    echo "FAIL: both containers have machine ID $first_machine" >&2
    exit 1
fi
echo "ok   different machine IDs: $first_machine, $second_machine"
if [[ -z $first_id || $first_id == "$second_id" ]]; then
    echo "FAIL: agent IDs are not different: '$first_id', '$second_id'" >&2
    exit 1
fi
echo "ok   different agent IDs: $first_id, $second_id"
sudo podman rm -f "$second" >/dev/null

echo "===== a badly cleaned image: registered, only the machine ID cleared"
sudo podman stop "$first" >/dev/null
sudo podman commit -q "$first" "$stale_image" >/dev/null
sudo podman rm -f "$first" >/dev/null
# The machine ID may be in the file or only mounted over it at boot. Either
# way the image ends up with an empty one, as the cleanup says.
# commit would make the truncate command the image's CMD: keep the init one.
init_cmd=$(sudo podman image inspect --format '{{json .Config.Cmd}}' "$image")
[[ $init_cmd == '['* ]] || { echo "FAIL: the image has no CMD to keep: $init_cmd" >&2; exit 1; }
sudo podman run --name "$scratch" "$stale_image" truncate -s 0 /etc/machine-id
sudo podman commit -q --change "CMD $init_cmd" "$scratch" "$stale_image" >/dev/null
sudo podman rm -f "$scratch" >/dev/null
sudo podman run --rm "$stale_image" test -s /var/lib/fake-edr-register/registered ||
    { echo "FAIL: the badly cleaned image has no marker, so it tests nothing" >&2; exit 1; }
echo "ok   the badly cleaned image carries the marker for agent ID $first_id"
boot "$clone" "$stale_image"
echo "== $clone"
in_container "$clone" /repo/tests/golden-image/check-first-boot.sh clone "$first_machine" "$first_id"

echo "golden image tests passed on AlmaLinux $release"
