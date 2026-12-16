#!/bin/bash
# Prove that verify-units.sh accepts good units and rejects bad ones.
# Plain `systemd-analyze verify` exits 0 on a misspelled directive.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export AGENT_DIR=$tmp/agent
mkdir "$AGENT_DIR"
touch "$AGENT_DIR/demo-agent"
failed=0

unit() { # CASE NAME LINES
    mkdir -p "$tmp/$1/$(dirname "$2")"
    printf '%b\n' "$3" >"$tmp/$1/$2"
}
expect() { # pass|fail CASE [TEXT THE OUTPUT MUST CONTAIN]
    local got=pass output
    output=$("$here/verify-units.sh" "$tmp/$2" 2>&1) || got=fail
    # A bad unit must be rejected for the right reason, not because the check broke.
    if [[ $got == "$1" && $output == *"${3:-}"* ]]; then
        echo "ok   $2 ($mode mode): $got"
    else
        printf 'FAIL %s (%s mode): expected %s %s, got %s\n%s\n' "$2" "$mode" "$1" "${3:+mentioning $3}" "$got" "$output" >&2
        failed=1
    fi
}

service='[Unit]\nDescription=Demo\n[Service]\nExecStart=/usr/bin/true\n'
unit good demo.service "$service"
unit agent demo.service '[Service]\nExecStart=/usr/local/libexec/demo-agent --flag'
unit template demo.socket '[Socket]\nListenStream=127.0.0.1:1\nAccept=yes'
unit template demo@.service "$service"
unit misspelled demo.service "${service}Retsart=always"
unit bad-value demo.service "${service}ProtectSystem=banana"
unit missing-program demo.service '[Service]\nExecStart=/opt/nope/missing'
unit bad-dropin demo.service "$service"
unit bad-dropin demo.service.d/10-typo.conf '[Service]\nNoNewPrivilege=yes'
unit 01-parent shared.service "$service"
unit 02-child shared.service.d/10-good.conf '[Service]\nNoNewPrivileges=yes'
unit 03-bad-child shared.service.d/10-typo.conf '[Service]\nNoNewPrivilege=yes'
unit 00-orphan shared.service.d/10-good.conf '[Service]\nNoNewPrivileges=yes'
unit future-dropin demo.service "$service"
unit future-dropin demo.service.d/10-new-el99.conf '[Service]\nNotInventedYet=yes'

modes=(host)
if systemd-analyze --help | grep -q -- --recursive-errors; then modes+=(root); fi
for mode in "${modes[@]}"; do
    export VERIFY_UNITS_MODE=$mode
    for case in good agent template future-dropin 02-child; do expect pass "$case"; done
    expect fail misspelled Retsart
    expect fail bad-value banana
    expect fail missing-program /opt/nope/missing
    expect fail bad-dropin NoNewPrivilege
    expect fail 03-bad-child NoNewPrivilege
    expect fail 00-orphan 'no unit found'
done
exit "$failed"
