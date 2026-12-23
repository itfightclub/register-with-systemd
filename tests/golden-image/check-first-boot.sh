#!/bin/bash
# Scenario 11, first boot: run inside a container booted from an image, by
# run-golden-image.sh.
#
# Usage: check-first-boot.sh fresh
#        check-first-boot.sh clone OLD-MACHINE-ID OLD-AGENT-ID
#   fresh  booted from the golden image: one plain registration
#   clone  booted from an image made from a registered machine, with only the
#          machine ID cleared: the stale marker is detected, and the
#          registration is forced, giving a new agent ID
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
# shellcheck source=../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }

mode=${1:-}
case $mode in
    fresh) (($# == 1)) || { echo "usage: ${0##*/} fresh | clone OLD-MACHINE-ID OLD-AGENT-ID" >&2; exit 64; } ;;
    clone) (($# == 3)) || { echo "usage: ${0##*/} fresh | clone OLD-MACHINE-ID OLD-AGENT-ID" >&2; exit 64; }
        old_machine=$2 old_id=$3 ;;
    *) echo "usage: ${0##*/} fresh | clone OLD-MACHINE-ID OLD-AGENT-ID" >&2; exit 64 ;;
esac

machine_id=$(cat /etc/machine-id)
if [[ $machine_id =~ ^[0-9a-f]{32}$ ]]; then ok "machine ID: $machine_id"; else fail "no valid machine ID: '$machine_id'"; exit 1; fi

check wait_for "the agent is active" has_state fake-edr.service active
check wait_for "the agent reports registered=true" status_is '.registered == true'
check wait_for "the agent reports machine_match=true" status_is '.machine_match == true'
check expect_prop fake-edr-register.service Result success

id=$(agent_id)
marker=/var/lib/fake-edr-register/registered
if [[ -n $id ]] && status_is ".agent_id == \"$id\"" && grep -qx "agent_id=$id" "$marker"; then
    ok "agent ID $id in fake-edr's state, /status and the marker"
else
    fail "agent ID: state '$id', /status $(status_json | jq -c .agent_id), marker $(grep agent_id "$marker")"
    rc=1
fi
if grep -qx "machine_id=$machine_id" "$marker"; then
    ok "the marker names this machine"
else
    fail "marker: $(grep machine_id "$marker"), this machine: $machine_id"
    rc=1
fi

done_at=$(prop fake-edr-register.service ExecMainExitTimestampMonotonic)
started_at=$(prop fake-edr.service ExecMainStartTimestampMonotonic)
if ((done_at > 0 && started_at > 0 && done_at <= started_at)); then
    ok "the registration finished before the agent started"
else
    fail "order: registration finished at $done_at, agent started at $started_at (monotonic, µs)"
    rc=1
fi

# The registration script's entries written on this machine. An image made
# from a running machine can carry that machine's journal; _MACHINE_ID keeps
# its entries out.
journalctl --sync
entries=$(journalctl --no-pager -q -o json |
    jq -c --arg m "$machine_id" 'select(.SYSLOG_IDENTIFIER == "fake-edr-register" and ._MACHINE_ID == $m)')
events=$(jq -r '.FAKE_EDR_REGISTER_EVENT // empty' <<<"$entries" | tr '\n' ' ')
forced=$(jq -r 'select(.FAKE_EDR_REGISTER_EVENT == "registered") | .FAKE_EDR_REGISTER_FORCED' <<<"$entries")
case $mode in
    fresh)
        if [[ $events == "registered " && $forced == false ]]; then
            ok "journal: one plain registration"
        else
            fail "journal: expected one plain registration, got events '${events}', forced '${forced}'"
            rc=1
        fi
        ;;
    clone)
        if [[ $events == "clone_detected registered " && $forced == true ]]; then
            ok "journal: the clone was detected, then a forced registration"
        else
            fail "journal: expected clone_detected then a forced registration, got events '${events}', forced '${forced}'"
            rc=1
        fi
        seen=$(jq -r 'select(.FAKE_EDR_REGISTER_EVENT == "clone_detected") | .FAKE_EDR_REGISTER_MARKER_MACHINE_ID' <<<"$entries")
        if [[ $seen == "$old_machine" ]]; then
            ok "the warning names the machine the image was made from"
        else
            fail "clone_detected names machine '$seen', expected $old_machine"
            rc=1
        fi
        if [[ -n $id && $id != "$old_id" ]]; then
            ok "a new agent ID, not the one in the image ($old_id)"
        else
            fail "the agent ID is still the one in the image: $old_id"
            rc=1
        fi
        ;;
esac
if out=$(rpm -V fake-edr 2>&1); then ok "rpm -V fake-edr is clean"; else fail "rpm -V fake-edr: $out"; rc=1; fi
exit "$rc"
