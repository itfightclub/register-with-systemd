#!/bin/bash
# Sign the RPMs in OUTDIR/rpms/ with a throwaway key and publish local dnf
# repositories, the way a vendor would, for the live tests:
#
#   OUTDIR/RPM-GPG-KEY-register-with-systemd   public key only
#   OUTDIR/keyid                               the key's ID, for the tests
#   OUTDIR/repo/good/       signed packages              repomd.xml signed
#   OUTDIR/repo/unsigned/   fake-edr unsigned            repomd.xml signed
#   OUTDIR/repo/tampered/   fake-edr signed, then changed repomd.xml signed
#
# The private key lives only in a temporary GNUPGHOME and is deleted on exit.
# Usage: sign-and-publish.sh OUTDIR
# Needs: gnupg2, rpm-sign, createrepo_c.
set -euo pipefail

if (($# != 1)) || [[ ! -d $1/rpms ]]; then
    echo "usage: ${0##*/} OUTDIR   (OUTDIR/rpms/ must hold the unsigned RPMs)" >&2
    exit 64
fi
out=$1
GNUPGHOME=$(mktemp -d)
export GNUPGHOME
trap 'gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$GNUPGHOME"' EXIT

# RSA 4096 with SHA-256: EL10's rpm rejects SHA-1 and weak keys, and RSA
# verifies on EL8's rpm as well.
gpg --batch --quiet --passphrase '' --quick-gen-key \
    'register-with-systemd throwaway test key <noreply@example.invalid>' rsa4096 sign 1d
keyid=$(gpg --list-keys --with-colons --no-auto-check-trustdb | awk -F: '$1 == "pub" { print $5; exit }')
gpg --armor --export "$keyid" >"$out/RPM-GPG-KEY-register-with-systemd"
printf '%s\n' "$keyid" >"$out/keyid"

sign_rpms() { # FILE...
    rpmsign --addsign --define "_gpg_name $keyid" --define "_gpg_digest_algo sha256" "$@" >/dev/null
}
publish() { # DIR
    createrepo_c --quiet "$1"
    gpg --batch --yes --quiet --detach-sign --armor "$1/repodata/repomd.xml"
}

rm -rf "$out/repo"
mkdir -p "$out/repo/good" "$out/repo/unsigned" "$out/repo/tampered"

cp "$out"/rpms/*.rpm "$out/repo/good/"
sign_rpms "$out"/repo/good/*.rpm
publish "$out/repo/good"

first=$(cd "$out/rpms" && ls fake-edr-1.0.0-1.*.rpm)
cp "$out/rpms/$first" "$out/repo/unsigned/"
publish "$out/repo/unsigned"

# Change one byte near the end of the payload of a signed package.
cp "$out/repo/good/$first" "$out/repo/tampered/"
file=$out/repo/tampered/$first
offset=$(($(stat -c %s "$file") - 64))
byte=$(od -An -tu1 -j "$offset" -N1 "$file" | tr -d ' ')
printf '%b' "\\$(printf %03o $(((byte + 1) % 256)))" | dd of="$file" bs=1 seek="$offset" conv=notrunc status=none
publish "$out/repo/tampered"

echo "signed with throwaway key $keyid; repositories in $out/repo"
