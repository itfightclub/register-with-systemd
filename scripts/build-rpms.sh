#!/bin/bash
# Build the RPMs, unsigned, into OUTDIR/rpms/. Releases 1 and 2 of each
# package are built, so tests can upgrade.
#
# Usage: build-rpms.sh vendor|register|all OUTDIR
#   vendor    fake-edr: static binaries, built once (on EL9) for every release
#   register  fake-edr-register: noarch, but built on each release, so its
#             systemd macros and dist tag match the release it installs on
# The binaries carry no git information (-buildvcs=false): CI's checkout may
# belong to another user, where git refuses to run, and builds should not
# depend on it anyway.
# Needs: rpm-build, and systemd-rpm-macros (EL9 and later) or systemd (EL8);
# golang for vendor. run-live.sh installs them in throwaway containers.
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if (($# != 2)) || [[ ! $1 =~ ^(vendor|register|all)$ ]]; then
    echo "usage: ${0##*/} vendor|register|all OUTDIR" >&2
    exit 64
fi
what=$1
out=$2
mkdir -p "$out/rpms"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

rpmbuild_release() { # SPEC SOURCEDIR RELEASE
    rpmbuild -bb --quiet \
        --define "_topdir $work/rpmbuild" \
        --define "_sourcedir $2" \
        --define "release_number $3" \
        "$1"
}

build_vendor() {
    local spec=$repo/fake-edr/packaging/fake-edr.spec version release src cmd
    version=$(awk '$1 == "Version:" { print $2; exit }' "$spec")
    for release in 1 2; do
        src=$work/vendor-$release
        mkdir -p "$src"
        for cmd in fake-edr fake-edrctl; do
            (cd "$repo/fake-edr" && CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -buildvcs=false \
                -ldflags "-s -w -X main.version=$version-$release" -o "$src/$cmd" "./cmd/$cmd")
            # One build must run on EL8, 9 and 10: refuse a dynamically linked binary.
            if ldd "$src/$cmd" >/dev/null 2>&1; then
                echo "FAIL: $cmd is dynamically linked" >&2
                exit 1
            fi
        done
        install -m 0644 "$repo"/fake-edr/packaging/fake-edr.{service,conf} "$repo/LICENSE" "$repo/fake-edr/VENDOR.md" "$src/"
        rpmbuild_release "$spec" "$src" "$release"
    done
}

build_register() {
    local dir=$repo/fake-edr-register release src
    for release in 1 2; do
        src=$work/register-$release
        mkdir -p "$src"
        install -m 0755 "$dir/fake-edr-register" "$src/"
        install -m 0644 "$dir/fake-edr-register.service" "$dir/fake-edr.service.d/10-fake-edr-register.conf" \
            "$dir/README.md" "$repo/LICENSE" "$src/"
        install -m 0600 "$dir/token" "$src/"
        rpmbuild_release "$dir/fake-edr-register.spec" "$src" "$release"
    done
}

case $what in
    vendor) build_vendor ;;
    register) build_register ;;
    all) build_vendor && build_register ;;
esac

find "$work/rpmbuild/RPMS" -name '*.rpm' -exec cp {} "$out/rpms/" \;
ls -1 "$out/rpms"
