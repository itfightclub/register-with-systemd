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
# A throwaway key needs no web of trust. Without this, gpg asks for a
# trustdb check after the key is made ("please do a --check-trustdb").
# It applies to rpmsign's gpg calls too.
echo 'trust-model always' >"$GNUPGHOME/gpg.conf"

# RSA 4096 with SHA-256: EL10's rpm rejects SHA-1 and weak keys, and RSA
# verifies on EL8's rpm as well.
gpg --batch --quiet --passphrase '' --quick-gen-key \
    'register-with-systemd throwaway test key <noreply@example.invalid>' rsa4096 sign 1d
keyid=$(gpg --list-keys --with-colons | awk -F: '$1 == "pub" { print $5; exit }')
gpg --armor --export "$keyid" >"$out/RPM-GPG-KEY-register-with-systemd"
printf '%s\n' "$keyid" >"$out/keyid"

sign_rpms() { # FILE...
    # GPG_TTY tells pinentry where to ask for a passphrase. This key has none
    # and nothing runs on a terminal, but rpmsign warns when it is unset.
    GPG_TTY=/dev/null rpmsign --addsign --define "_gpg_name $keyid" --define "_gpg_digest_algo sha256" "$@" >/dev/null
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

# Change one byte in the signed header of a signed package: the first letter
# of its Summary. dnf checks the signature from the header alone, so a change
# in the payload would get past that check and fail later, at unpacking.
cp "$out/repo/good/$first" "$out/repo/tampered/"
file=$out/repo/tampered/$first
offset=$(grep -abo 'Demo security agent' "$file" | head -n 1 | cut -d: -f1)
if [[ -z $offset ]]; then
    echo "FAIL: the Summary to tamper with was not found in $first" >&2
    exit 1
fi
printf 'X' | dd of="$file" bs=1 seek="$offset" conv=notrunc status=none
publish "$out/repo/tampered"

echo "signed with throwaway key $keyid; repositories in $out/repo"
