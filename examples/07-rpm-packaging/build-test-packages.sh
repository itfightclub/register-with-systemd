#!/bin/bash
# Build the two packages that test.sh needs: v1 is the real one, and v2 is a
# made-up next version in which the program, unit and settings have all changed.
#
# Usage: build-test-packages.sh OUTPUT-DIRECTORY
set -euo pipefail

out=$(realpath -m "${1:?usage: ${0##*/} OUTPUT-DIRECTORY}")
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
copy=$(mktemp -d)
trap 'rm -rf "$copy"' EXIT

change() { # FILE OLD NEW   (fails if OLD is not there)
    local text
    text=$(<"$copy/$1")
    [[ $text == *"$2"* ]] || { echo "'$2' not found in $1" >&2; exit 1; }
    printf '%s\n' "${text/"$2"/$3}" >"$copy/$1"
}

rm -f "$out"/v[12]/*.rpm # test.sh expects one package in each
examples/07-rpm-packaging/build.sh "$out/v1"

cp -r agent examples LICENSE "$copy/"
change agent/heartbeat-agent '"starting, ' '"version 2 starting, '
change examples/02-restart-and-dependencies/heartbeat-agent.env HEARTBEAT_INTERVAL=5 HEARTBEAT_INTERVAL=10
change examples/07-rpm-packaging/heartbeat-agent.service '[Service]' $'[Service]\nEnvironment=UNIT_VERSION=2'
change examples/07-rpm-packaging/heartbeat-agent.spec 0.1.0 0.2.0
"$copy/examples/07-rpm-packaging/build.sh" "$out/v2"
