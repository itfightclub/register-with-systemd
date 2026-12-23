#!/bin/bash
# Test fake-edr-register's logic without systemd: the marker, clone
# detection, --force, retries and backoff, exit codes, token file checks, and
# that the token is never printed. It runs a copy of the script whose paths
# point into a temporary root, with stubs for fake-edrctl and sleep.
#
# Runs as root, or as a user with password-less sudo: the script must run as
# root and insists the token file is owned by root. Without either, the test
# reports itself skipped. CI runs it as root.
#
# Each check's condition is a single-quoted string, evaluated after its run;
# the helpers it calls (marker, count, lines) are used only inside them.
# shellcheck disable=SC2016,SC2317
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
token=ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz
this_machine=0123456789abcdef0123456789abcdef
other_machine=fedcba9876543210fedcba9876543210

as_root() { if ((EUID == 0)); then "$@"; else sudo -n "$@"; fi; }
if ((EUID != 0)) && ! sudo -n true 2>/dev/null; then
    echo "SKIPPED: needs root or password-less sudo to run the script as root"
    exit 0
fi

tmp=$(mktemp -d)
trap 'as_root rm -rf "$tmp"' EXIT
failed=0

# The copy under test: only the four path lines differ from the shipped script.
script=$tmp/fake-edr-register
sed -e "s|^readonly marker_dir=/var/lib/|readonly marker_dir=$tmp/root/var/lib/|" \
    -e "s|^readonly token_file=/etc/|readonly token_file=$tmp/root/etc/|" \
    -e "s|^readonly machine_id_file=/etc/|readonly machine_id_file=$tmp/root/etc/|" \
    -e "s|^readonly ctl=/usr/bin/fake-edrctl|readonly ctl=$tmp/bin/fake-edrctl|" \
    "$repo/fake-edr-register/fake-edr-register" >"$script"
chmod 0755 "$script"
changed=$(diff "$repo/fake-edr-register/fake-edr-register" "$script" | grep -c '^>' || true)
if ((changed != 4)); then
    echo "FAIL: expected to change 4 path lines in the copy, changed $changed" >&2
    exit 1
fi

# Stubs. fake-edrctl takes its exit codes, one per call, from $tmp/codes.
mkdir "$tmp/bin"
cat >"$tmp/bin/fake-edrctl" <<'EOF'
#!/bin/bash
dir=$(dirname "$(dirname "$0")")
# Record only whether --force was given: never the token.
printf '%s\n' "${5:-no-force}" >>"$dir/calls"
read -r code rest <"$dir/codes" || true
code=${code:-0}
printf '%s\n' "$rest" >"$dir/codes"
case $code in
    0) echo "registered: agent_id=11111111-2222-4333-8444-555555555555" ;;
    3) echo "fake-edrctl: registration rejected: the token did not match" >&2 ;;
    *) echo "fake-edrctl: temporary failure" >&2 ;;
esac
exit "$code"
EOF
printf '#!/bin/bash\nprintf "%%s\\n" "$1" >>"%s/sleeps"\n' "$tmp" >"$tmp/bin/sleep"
chmod 0755 "$tmp/bin/fake-edrctl" "$tmp/bin/sleep"

fresh() { # [TOKEN-FILE-CONTENT] [MODE]
    as_root rm -rf "$tmp/root" "$tmp/calls" "$tmp/sleeps"
    as_root mkdir -p "$tmp/root/etc/fake-edr-register" "$tmp/root/var/lib/fake-edr-register"
    printf '%s\n' "$this_machine" | as_root tee "$tmp/root/etc/machine-id" >/dev/null
    printf '%s\n' "${1-# a comment
$token}" | as_root tee "$tmp/root/etc/fake-edr-register/token" >/dev/null
    as_root chmod "${2:-0600}" "$tmp/root/etc/fake-edr-register/token"
    : >"$tmp/codes"
}
codes() { printf '%s\n' "$*" >"$tmp/codes"; }
run() { # ARGS...   sets $rc and $output
    rc=0
    output=$(as_root env PATH="$tmp/bin:/usr/bin:/bin" "$script" "$@" 2>&1) || rc=$?
}
marker() { as_root cat "$tmp/root/var/lib/fake-edr-register/registered" 2>/dev/null || true; }
count() { if [[ -f $tmp/$1 ]]; then wc -l <"$tmp/$1"; else echo 0; fi; }
lines() { if [[ -f $tmp/$1 ]]; then tr '\n' ' ' <"$tmp/$1" | sed 's/ $//'; fi; }

# CONDITION is evaluated here, after the run.
check() { # NAME CONDITION
    local name=$1 condition=$2
    if [[ $output == *"$token"* ]]; then
        printf 'FAIL %s: the token was printed\n' "$name" >&2
        failed=1
    elif eval "$condition"; then
        echo "ok   $name"
    else
        printf 'FAIL %s (exit %s, ctl calls: %s, sleeps: %s)\n%s\n' "$name" "$rc" "$(lines calls)" "$(lines sleeps)" "$output" >&2
        failed=1
    fi
}

fresh
run
check "first run registers and writes the marker" \
    '[[ $rc == 0 && $(lines calls) == no-force && $(marker) == *"machine_id=$this_machine"* && $(marker) == *agent_id=11111111-* ]]'

run
check "a second run on the same machine does nothing" \
    '[[ $rc == 0 && $(count calls) == 1 && $output == *"already registered"* ]]'

as_root sed -i "s/^machine_id=.*/machine_id=$other_machine/" "$tmp/root/var/lib/fake-edr-register/registered"
run
check "a marker from another machine re-registers with --force" \
    '[[ $rc == 0 && $(lines calls) == "no-force --force" && $(marker) == *"machine_id=$this_machine"* && $output == *"cloned image"* ]]'

fresh
run --force
check "--force passes --force to fake-edrctl" '[[ $rc == 0 && $(lines calls) == --force ]]'

fresh
codes 3
run
check "a rejected token fails at once, with no retry and no marker" \
    '[[ $rc == 3 && $(count calls) == 1 && $(count sleeps) == 0 && -z $(marker) ]]'

fresh
codes 9
sed -i 's/^    \*) echo "fake-edrctl: temporary failure" >&2 ;;$/    9) code=0 ;;\n&/' "$tmp/bin/fake-edrctl"
run
check "success without an agent_id is an error, with no marker" '[[ $rc == 1 && -z $(marker) ]]'
sed -i '/^    9) code=0 ;;$/d' "$tmp/bin/fake-edrctl"

fresh
codes 78
run
check "a configuration error is not retried" '[[ $rc == 78 && $(count calls) == 1 ]]'

fresh
codes 75 75 0
run
check "temporary failures are retried with growing delays" \
    '[[ $rc == 0 && $(count calls) == 3 && $(lines sleeps) == "2 4" && -n $(marker) ]]'

fresh
codes 75 75 75 75 75 75 75 75
run
check "it gives up after seven attempts" \
    '[[ $rc == 75 && $(count calls) == 7 && $(lines sleeps) == "2 4 8 16 30 30" && -z $(marker) ]]'

fresh "" 0600
run
check "an empty token file fails with 78" '[[ $rc == 78 && $(count calls) == 0 ]]'

fresh "# only a comment" 0600
run
check "a token file with only comments fails with 78" '[[ $rc == 78 && $(count calls) == 0 ]]'

fresh "$token" 0644
run
check "a token file readable by others fails with 78" '[[ $rc == 78 && $(count calls) == 0 && $output == *"0600"* ]]'

fresh
as_root rm "$tmp/root/etc/fake-edr-register/token"
run
check "a missing token file fails with 78" '[[ $rc == 78 && $(count calls) == 0 ]]'

fresh
printf '\n' | as_root tee "$tmp/root/etc/machine-id" >/dev/null
run
check "an empty machine ID fails with 78, before fake-edrctl" \
    '[[ $rc == 78 && $(count calls) == 0 && -z $(marker) ]]'

fresh
run --bogus
check "an unknown option fails with 64" '[[ $rc == 64 && $(count calls) == 0 ]]'

# As an ordinary user: the test's own, or nobody when the test runs as root.
not_root=()
if ((EUID == 0)); then
    chmod 0755 "$tmp" # mktemp -d made it 0700; nobody must reach the copy
    not_root=(setpriv --reuid=65534 --regid=65534 --clear-groups)
fi
rc=0
output=$("${not_root[@]}" env PATH="$tmp/bin:/usr/bin:/bin" "$script" 2>&1) || rc=$?
check "not root fails with 77" '[[ $rc == 77 ]]'

exit "$failed"
