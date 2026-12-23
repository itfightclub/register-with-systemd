#!/bin/bash
# Build both packages and publish the signed test repositories into OUTDIR,
# each step in a throwaway AlmaLinux container, so the containers under test
# have no build tools and never see the private key. For the GitHub runner;
# the dev container has no podman.
#
# Usage: build-test-repo.sh 8|9|10 OUTDIR
#
# fake-edr is built once, on AlmaLinux 9, the way a vendor ships one package
# for every release. fake-edr-register is built on the release under test,
# so its systemd macros match.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

case ${1:-} in
    8 | 9 | 10) release=$1 ;;
    *) echo "usage: ${0##*/} 8|9|10 OUTDIR" >&2; exit 64 ;;
esac
out=${2:?usage: ${0##*/} 8|9|10 OUTDIR}
[[ -d $out ]] || { echo "no such directory: $out" >&2; exit 64; }

in_container() { # IMAGE SCRIPT
    sudo podman run --rm -v "$PWD:/repo:ro" -v "$out:/out" "$1" bash -c "$2"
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
