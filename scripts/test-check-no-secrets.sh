#!/bin/bash
# Prove that check-no-secrets.sh finds each kind of secret and passes clean files.
# The fake secrets are built at run time, so none is ever stored in the repo.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failed=0

filler=$(printf 'A%.0s' {1..36})
dashes=-----
declare -A cases=(
    [classic-token]="gh""p_$filler"
    [fine-grained-token]="github""_pat_$filler"
    [pgp-key]="${dashes}BEGIN PGP PRIVATE KEY BLOCK$dashes"
    [rsa-key]="${dashes}BEGIN RSA PRIVATE KEY$dashes"
    [openssh-key]="${dashes}BEGIN OPENSSH PRIVATE KEY$dashes"
)

expect() { # pass|fail CASE
    local got=pass output
    output=$("$here/check-no-secrets.sh" "$tmp/$2" 2>&1) || got=fail
    # A failure must name the file, so a crashed grep does not count.
    if [[ $got == "$1" && ($1 == pass || $output == *"$tmp/$2/file"*) ]]; then
        echo "ok   $2: $got"
    else
        printf 'FAIL %s: expected %s, got %s\n%s\n' "$2" "$1" "$got" "$output" >&2
        failed=1
    fi
}

for name in "${!cases[@]}"; do
    mkdir "$tmp/$name"
    printf 'some text\n%s\n' "${cases[$name]}" >"$tmp/$name/file"
    expect fail "$name"
done

mkdir "$tmp/clean"
printf '%s\n' 'demo_token = ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz' 'BEGIN PUBLIC KEY' 'ghp_short' >"$tmp/clean/file"
expect pass clean
exit "$failed"
