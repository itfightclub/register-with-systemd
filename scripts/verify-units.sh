#!/bin/bash
# Check systemd unit files strictly: any warning about our units is a failure.
#
# Usage: verify-units.sh PATH...   (unit files, drop-ins or example directories)
#
# A unit is checked together with everything else in its example directory,
# because a socket needs its service and a drop-in needs its parent unit.
# The parent may also come from an earlier example, the nearest one that has it.
# Drop-ins named *-el9.conf or *-el10.conf are skipped on older releases.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
agent_dir=${AGENT_DIR:-$repo/agent}
unit_glob='.*\.(service|socket|timer|target|path|mount|slice)'

if (($# == 0)); then
    echo "usage: ${0##*/} PATH..." >&2
    exit 64
fi

# systemd-analyze on EL8 (239) has neither --root nor --recursive-errors.
mode=${VERIFY_UNITS_MODE:-}
if [[ -z $mode ]]; then
    if systemd-analyze --help | grep -q -- --recursive-errors; then mode=root; else mode=host; fi
fi
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Reduce the arguments to a unique list of directories that hold units.
dirs=()
for path in "$@"; do
    if [[ ! -e $path ]]; then
        echo "no such file or directory: $path" >&2
        exit 66
    fi
    [[ -d $path ]] || path=$(dirname "$path")
    [[ $path == *.d ]] && path=$(dirname "$path")
    path=$(cd "$path" && pwd)
    [[ " ${dirs[*]} " == *" $path "* ]] || dirs+=("$path")
done

# Copy units with sane modes; the working tree may be a mount where all files are 0777.
stage_units() { # SOURCE DEST
    local file dropin
    while IFS= read -r file; do
        install -D -m 0644 "$file" "$2/${file##*/}" || return 1
    done < <(find "$1" -maxdepth 1 -type f -regextype posix-extended -regex "$unit_glob")
    while IFS= read -r file; do
        dropin=${file##*/}
        if [[ $dropin =~ -el([0-9]+)\.conf$ ]] && ((BASH_REMATCH[1] > release)); then
            echo "skipped on EL$release: $dropin"
            continue
        fi
        install -D -m 0644 "$file" "$2/$(basename "$(dirname "$file")")/$dropin" || return 1
    done < <(find "$1" -mindepth 2 -maxdepth 2 -type f -path '*.d/*.conf')
    stage_parents "$1" "$2"
}

# A drop-in without its unit would not be checked at all, so find the unit.
stage_parents() { # SOURCE DEST
    local dropins unit sibling parent
    while IFS= read -r dropins; do
        unit=$(basename "$dropins" .d)
        [[ ! -e $2/$unit ]] || continue
        parent=
        for sibling in "$(dirname "$1")"/*/; do
            [[ ${sibling%/} < $1 && -f $sibling$unit ]] && parent=$sibling$unit
        done
        if [[ -z $parent ]]; then
            echo "no unit found for the drop-ins in ${dropins##*/}"
            return 1
        fi
        install -D -m 0644 "$parent" "$2/$unit" || return 1
    done < <(find "$1" -mindepth 1 -maxdepth 1 -type d -name '*.d')
}

# Programs named in Exec*= lines, without systemd's prefix characters.
exec_programs() { # DIR
    { grep -rhE '^Exec[A-Za-z]+=[^[:space:]]' "$1" || true; } |
        sed -E 's/^[^=]*=//; s/^[-@:+!]*//' | awk '$1 ~ /^\// { print $1 }' | sort -u
}

verify_in_root() { # UNIT_SOURCE ROOT
    local root=$2 units=$2/etc/systemd/system program
    mkdir -p "$units" "$root/usr/lib/systemd/system"
    cp /usr/lib/systemd/system/*.{target,slice} "$root/usr/lib/systemd/system/"
    stage_units "$1" "$units" || return 1
    # A program counts as present if this machine or the repo has it.
    while IFS= read -r program; do
        if [[ -x $program || -f $agent_dir/${program##*/} ]]; then
            install -D -m 0755 /dev/null "$root$program"
        fi
    done < <(exec_programs "$units")
    mapfile -t names < <(find "$units" -maxdepth 1 -type f -printf '%f\n' | sort)
    ((${#names[@]})) || return 0
    systemd-analyze verify --man=no --recursive-errors=yes --root="$root" "${names[@]}" 2>&1
}

verify_on_host() { # UNIT_SOURCE STAGE
    local output rc=0 agent
    mkdir -p "$2"
    stage_units "$1" "$2" || return 1
    mapfile -t names < <(find "$2" -maxdepth 1 -type f -printf '%p\n' | sort)
    ((${#names[@]})) || return 0
    output=$(systemd-analyze verify --man=no "${names[@]}" 2>&1) || rc=$?
    if ((rc != 0)) && [[ -z $output ]]; then
        echo "systemd-analyze failed with status $rc and no message"
        return 1
    fi
    # The agent may not be installed yet. Having it in the repo is enough.
    if [[ -d $agent_dir ]]; then
        while IFS= read -r agent; do
            output=$(grep -vE "Command [^ ]*/${agent##*/} is not executable" <<<"$output" || true)
        done < <(find "$agent_dir" -maxdepth 1 -type f)
    fi
    [[ -z $output ]] && return 0
    echo "$output"
    ((rc == 0)) || return 1
    # Status 0 with messages: fail only if they are about our units.
    local name
    for name in "${names[@]}"; do
        if grep -qF -e "${name##*/}" <<<"$output"; then return 1; fi
    done
}

failed=0
count=0
for dir in "${dirs[@]}"; do
    count=$((count + 1))
    rc=0
    if [[ $mode == root ]]; then
        verify_in_root "$dir" "$tmp/$count" || rc=$?
    else
        verify_on_host "$dir" "$tmp/$count" || rc=$?
    fi
    if ((rc == 0)); then
        echo "ok   units in ${dir#"$repo"/}"
    else
        echo "FAIL units in ${dir#"$repo"/}" >&2
        failed=1
    fi
done
exit "$failed"
