#!/bin/bash
# Prove that verify-units.sh accepts good units and rejects bad ones.
# Plain `systemd-analyze verify` exits 0 on a misspelled directive, so every
# rejection must also name the reason: a crashed check must not count as a pass.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export UNIT_SEARCH_ROOT=$tmp
export REPO_PROGRAMS=demo-agent
failed=0

unit() { # CASE NAME LINES
    mkdir -p "$tmp/$1/$(dirname "$2")"
    printf '%b\n' "$3" >"$tmp/$1/$2"
}
expect() { # pass|fail CASE [TEXT THE OUTPUT MUST CONTAIN]
    local got=pass output
    output=$("$here/verify-units.sh" "$tmp/$2" 2>&1) || got=fail
    if [[ $got == "$1" && $output == *"${3:-}"* ]]; then
        echo "ok   $2 ($mode mode): $got"
    else
        printf 'FAIL %s (%s mode): expected %s %s, got %s\n%s\n' "$2" "$mode" "$1" "${3:+mentioning $3}" "$got" "$output" >&2
        failed=1
    fi
}

service='[Unit]\nDescription=Demo\n[Service]\nExecStart=/usr/bin/true\n'
unit good demo.service "$service"
unit agent demo.service '[Service]\nExecStart=/opt/demo/bin/demo-agent run'
unit misspelled demo.service "${service}Retsart=always"
unit bad-value demo.service "${service}ProtectSystem=banana"
unit missing-program demo.service '[Service]\nExecStart=/opt/nope/missing'
unit bad-dropin demo.service "$service"
unit bad-dropin demo.service.d/10-typo.conf '[Service]\nNoNewPrivilege=yes'
unit future-dropin demo.service "$service"
unit future-dropin demo.service.d/10-new-el99.conf '[Service]\nNotInventedYet=yes'

# The real layout: the vendor's unit in one directory, our drop-in and the
# oneshot it requires in another.
unit vendor shared.service "$service"
unit companion oneshot.service '[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=/usr/bin/true'
unit companion shared.service.d/10-link.conf '[Unit]\nRequires=oneshot.service\nAfter=oneshot.service'
unit bad-companion shared.service.d/10-typo.conf '[Service]\nNoNewPrivilege=yes'
unit missing-requires shared.service.d/10-link.conf '[Unit]\nRequires=nowhere-to-be-found.service'
unit orphan lonely.service.d/10-good.conf '[Service]\nNoNewPrivileges=yes'
unit twin-a twin.service "$service"
unit twin-b twin.service "$service"
unit twin-dropin twin.service.d/10-good.conf '[Service]\nNoNewPrivileges=yes'

modes=(host)
if grep -q -- --recursive-errors <<<"$(systemd-analyze --help)"; then modes+=(root); fi
for mode in "${modes[@]}"; do
    export VERIFY_UNITS_MODE=$mode
    for case in good agent future-dropin vendor companion; do expect pass "$case"; done
    expect fail misspelled Retsart
    expect fail bad-value banana
    expect fail missing-program /opt/nope/missing
    expect fail bad-dropin NoNewPrivilege
    expect fail bad-companion NoNewPrivilege
    expect fail orphan 'no unit found'
    expect fail twin-dropin 'more than one unit'
    expect fail missing-requires nowhere-to-be-found
    mkdir -p "$tmp/empty"
    expect fail empty 'no units or drop-ins found'
done

# --all must find a directory that holds only drop-ins, check it against its
# parent elsewhere, and ignore copies in build output. Its own tree, so the
# names cannot collide with the cases above.
all=$(mktemp -d)
trap 'rm -rf "$tmp" "$all"' EXIT
mkdir -p "$all/good/vendor" "$all/good/ours/agent.service.d" "$all/good/build" \
    "$all/bad/vendor" "$all/bad/ours/agent.service.d"
printf '%b\n' "$service" >"$all/good/vendor/agent.service"
printf '%b\n' "$service" >"$all/good/build/agent.service"
printf '[Service]\nNoNewPrivileges=yes\n' >"$all/good/ours/agent.service.d/10-good.conf"
printf '%b\n' "$service" >"$all/bad/vendor/agent.service"
printf '[Service]\nNoNewPrivilege=yes\n' >"$all/bad/ours/agent.service.d/10-typo.conf"
for mode in "${modes[@]}"; do
    export VERIFY_UNITS_MODE=$mode
    got=pass
    output=$(UNIT_SEARCH_ROOT=$all/good "$here/verify-units.sh" --all "$all/good" 2>&1) || got=fail
    if [[ $got == pass && $output == *"ok   units in $all/good/ours"* && $output == *"ok   units in $all/good/vendor"* ]]; then
        echo "ok   --all finds drop-in-only directories ($mode mode)"
    else
        printf 'FAIL --all on a good tree (%s mode): got %s\n%s\n' "$mode" "$got" "$output" >&2
        failed=1
    fi
    got=pass
    output=$(UNIT_SEARCH_ROOT=$all/bad "$here/verify-units.sh" --all "$all/bad" 2>&1) || got=fail
    if [[ $got == fail && $output == *NoNewPrivilege* && $output == *"FAIL units in $all/bad/ours"* ]]; then
        echo "ok   --all rejects a bad drop-in-only directory ($mode mode)"
    else
        printf 'FAIL --all on a bad tree (%s mode): got %s\n%s\n' "$mode" "$got" "$output" >&2
        failed=1
    fi
done
exit "$failed"
