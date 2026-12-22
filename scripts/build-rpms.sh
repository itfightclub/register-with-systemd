#!/bin/bash
# Build the static binaries and the RPMs, unsigned, into OUTDIR/rpms/.
# Releases 1 and 2 of each package are built, so tests can upgrade.
#
# Usage: build-rpms.sh OUTDIR
# The binaries carry no git information (-buildvcs=false): CI's checkout may
# belong to another user, where git refuses to run, and builds should not
# depend on it anyway.
# Needs: golang, rpm-build, systemd-rpm-macros (run-live.sh installs them in
# a throwaway AlmaLinux 9 container).
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if (($# != 1)); then
    echo "usage: ${0##*/} OUTDIR" >&2
    exit 64
fi
out=$1
mkdir -p "$out/rpms"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

spec=$repo/fake-edr/packaging/fake-edr.spec
version=$(awk '$1 == "Version:" { print $2; exit }' "$spec")

for release in 1 2; do
    src=$work/src-$release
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
    rpmbuild -bb --quiet \
        --define "_topdir $work/rpmbuild" \
        --define "_sourcedir $src" \
        --define "release_number $release" \
        "$spec"
done

find "$work/rpmbuild/RPMS" -name '*.rpm' -exec cp {} "$out/rpms/" \;
ls -1 "$out/rpms"
