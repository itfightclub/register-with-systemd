#!/bin/bash
# Scenario 11b: an image root built with "dnf --installroot" on a host where
# systemd is running. rpm runs the scriptlets chrooted into the image root,
# so %post must find no running systemd there: it enables both units in the
# image root, and registers, enables and starts nothing on the host.
#
# This suite downloads a minimal AlmaLinux root (systemd and its
# dependencies) from the release's own repositories.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0

root=/var/tmp/image-root
# shellcheck source=/dev/null
releasever=$(. /etc/os-release && echo "${VERSION_ID%%.*}")
use_repo register-with-systemd good
# Whether dnf reads repositories and keys from the host or from the image
# root differs between versions; give it the same files in both places.
mkdir -p "$root/etc/yum.repos.d" "$root/etc/pki/rpm-gpg" "$root/srv"
cp -a /etc/yum.repos.d/. "$root/etc/yum.repos.d/"
cp -a /etc/pki/rpm-gpg/. "$root/etc/pki/rpm-gpg/"
cp -a "$artifacts" "$root/srv/"

if out=$(dnf -y --installroot "$root" --releasever "$releasever" \
    --setopt=install_weak_deps=False --nodocs install fake-edr-register 2>&1); then
    ok "dnf --installroot installed fake-edr-register into $root"
else
    fail "dnf --installroot install fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
printf '%s\n' "$out" | grep '^fake-edr-register:' || true

# In the image root: both units enabled, nothing registered.
for unit in fake-edr-register.service fake-edr.service; do
    if [[ -L $root/etc/systemd/system/multi-user.target.wants/$unit ]]; then
        ok "$unit is enabled in the image root"
    else
        fail "$unit is not enabled in the image root: no $root/etc/systemd/system/multi-user.target.wants/$unit"
        rc=1
    fi
done
for file in /var/lib/fake-edr-register/registered /var/lib/fake-edr/registration.json; do
    if [[ -e $root$file ]]; then fail "$root$file exists: the image root was registered"; rc=1; else ok "no $root$file"; fi
done
if grep -q 'registration will happen at first boot' <<<"$out"; then
    ok "%post saw no running systemd in the image root"
else
    fail "%post did not report an image build"
    rc=1
fi

# On the host: nothing installed, enabled, started or registered.
if rpm -q fake-edr fake-edr-register >/dev/null 2>&1; then fail "a package was installed on the host"; rc=1; else ok "neither package is installed on the host"; fi
for unit in fake-edr-register.service fake-edr.service; do
    if [[ -e /etc/systemd/system/multi-user.target.wants/$unit ]]; then
        fail "$unit was enabled on the host"
        rc=1
    else
        ok "$unit is not enabled on the host"
    fi
done
units=$(systemctl list-units --all --no-legend --plain 'fake-edr*' 2>&1)
if [[ -z $units ]]; then ok "the host's systemd knows no fake-edr unit"; else fail "the host's systemd has: $units"; rc=1; fi
for file in /var/lib/fake-edr-register/registered /var/lib/fake-edr/registration.json; do
    if [[ -e $file ]]; then fail "$file exists on the host"; rc=1; else ok "no $file on the host"; fi
done
journalctl --sync
# Captured first, so a failing journalctl or jq fails the check instead of
# looking like an empty result.
if ! entries=$(set -o pipefail; journalctl --no-pager -q -o json | jq -c 'select(.SYSLOG_IDENTIFIER == "fake-edr-register")'); then
    fail "could not read the host's journal"
    rc=1
elif [[ -n $entries ]]; then
    fail "the registration script ran on the host"
    rc=1
else
    ok "the registration script did not run on the host"
fi
# Not a check of our package: dnf installs systemd into the root, and its
# scriptlet writes a machine ID there. GOLDEN-IMAGE.md says to empty it.
echo "info $root/etc/machine-id holds $(stat -c %s "$root/etc/machine-id" 2>/dev/null || echo no) bytes"

exit "$rc"
