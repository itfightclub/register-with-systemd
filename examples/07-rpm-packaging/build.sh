#!/bin/bash
# Build the package for the release this runs on. Needs rpm-build and
# systemd-rpm-macros, but not root.
#
# Usage: build.sh OUTPUT-DIRECTORY
set -euo pipefail

out=$(realpath -m "${1:?usage: ${0##*/} OUTPUT-DIRECTORY}")
cd "$(dirname "${BASH_SOURCE[0]}")"
top=$(mktemp -d)
trap 'rm -rf "$top"' EXIT

# The program, settings and drop-in come from the earlier chapters.
mkdir "$top/SOURCES"
install -m 0644 ../../agent/heartbeat-agent heartbeat-agent.service ../../LICENSE \
    ../02-restart-and-dependencies/heartbeat-agent.env \
    ../05-hardening/heartbeat-agent.service.d/hardening-el9.conf "$top/SOURCES/"
rpmbuild -bb --quiet --define "_topdir $top" heartbeat-agent.spec
rpms=("$top"/RPMS/noarch/*.rpm)

# Without systemd-rpm-macros, rpmbuild can succeed and leave the literal text
# %systemd_post in the package, which would then fail on every machine.
scripts=$(rpm -qp --scripts "${rpms[@]}")
if [[ $scripts == *%systemd* ]]; then
    echo "systemd macros were not expanded; is systemd-rpm-macros installed?" >&2
    exit 1
fi
mkdir -p "$out"
cp "${rpms[@]}" "$out/"
for rpm in "${rpms[@]}"; do echo "$out/${rpm##*/}"; done
