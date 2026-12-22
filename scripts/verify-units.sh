#!/bin/bash
# Check systemd unit files strictly: any warning about our units is a failure.
# A plain `systemd-analyze verify` exits 0 on a misspelled directive.
#
# Usage: verify-units.sh PATH...      (unit files, drop-ins or directories)
#        verify-units.sh --all [ROOT]  (every directory under ROOT, default the
#                                       repo, that holds units or drop-ins)
#
# A unit is checked together with everything else in its directory, because
# a drop-in needs its parent unit and a Requires= needs its target. When a
# drop-in's parent is not in the same directory, it is looked up under
# UNIT_SEARCH_ROOT (default: the repo) and must be unique there: the drop-in
# for the vendor's fake-edr.service lives in fake-edr-register/, the unit
# itself in fake-edr/packaging/.
# Drop-ins named *-el9.conf or *-el10.conf are skipped on older releases.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
search_root=${UNIT_SEARCH_ROOT:-$repo}
unit_glob='.*\.(service|socket|timer|target|path|mount|slice)'
unit_names=(-name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.target'
    -o -name '*.path' -o -name '*.mount' -o -name '*.slice')
# Never search git's data or build output: copies there are not sources.
prune=(-path '*/.git' -o -path '*/dist' -o -path '*/build' -o -path '*/rpmbuild')

# Directories under ROOT that hold units, or drop-in directories (*.d/*.conf).
# A drop-in belongs to the directory that holds its *.d directory.
unit_dirs() { # ROOT
    local file dir
    while IFS= read -r -d '' file; do
        dir=$(dirname "$file")
        [[ $dir == *.d && $file == *.conf ]] && dir=$(dirname "$dir")
        printf '%s\n' "$dir"
    done < <(find "$1" \( "${prune[@]}" \) -prune -o -type f \
        \( "${unit_names[@]}" -o -path '*.d/*.conf' \) -print0) | sort -u
}

# Programs this repo builds or ships. Units may name them before they are installed.
repo_programs() {
    if [[ -n ${REPO_PROGRAMS+set} ]]; then
        tr ' ' '\n' <<<"$REPO_PROGRAMS"
        return
    fi
    [[ ! -d $repo/fake-edr/cmd ]] || find "$repo/fake-edr/cmd" -mindepth 1 -maxdepth 1 -type d -printf '%f\n'
    [[ ! -d $repo/fake-edr-register ]] || find "$repo/fake-edr-register" -maxdepth 1 -type f ! -name '*.*' -printf '%f\n'
}

if (($# == 0)) || [[ $1 == --all && $# -gt 2 ]]; then
    echo "usage: ${0##*/} PATH... | --all [ROOT]" >&2
    exit 64
fi
if [[ $1 == --all ]]; then
    root=${2:-$repo}
    mapfile -t found_dirs < <(unit_dirs "$root")
    if ((${#found_dirs[@]} == 0)); then
        echo "no units under ${root}"
        exit 0
    fi
    set -- "${found_dirs[@]}"
fi

# systemd-analyze on EL8 (239) has neither --root nor --recursive-errors.
mode=${VERIFY_UNITS_MODE:-}
if [[ -z $mode ]]; then
    if grep -q -- --recursive-errors <<<"$(systemd-analyze --help)"; then mode=root; else mode=host; fi
fi
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")
mapfile -t programs < <(repo_programs | sed '/^$/d')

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

is_repo_program() { # NAME
    local p
    for p in "${programs[@]}"; do [[ $p == "$1" ]] && return 0; done
    return 1
}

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
    local dropins unit found
    while IFS= read -r dropins; do
        unit=$(basename "$dropins" .d)
        [[ ! -e $2/$unit ]] || continue
        mapfile -t found < <(find "$search_root" \( "${prune[@]}" \) -prune -o \
            -type f -name "$unit" ! -path "$1/$unit" -print)
        case ${#found[@]} in
            0) echo "no unit found for the drop-ins in ${dropins##*/}"; return 1 ;;
            1) install -D -m 0644 "${found[0]}" "$2/$unit" || return 1 ;;
            *) printf 'more than one unit %s found for its drop-ins:\n%s\n' "$unit" "$(printf '  %s\n' "${found[@]}")"
               return 1 ;;
        esac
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
    # A program counts as present if this machine has it or the repo provides it.
    while IFS= read -r program; do
        if [[ -x $program ]] || is_repo_program "${program##*/}"; then
            install -D -m 0755 /dev/null "$root$program"
        fi
    done < <(exec_programs "$units")
    mapfile -t names < <(find "$units" -maxdepth 1 -type f -printf '%f\n' | sort)
    ((${#names[@]})) || { echo "no units or drop-ins found"; return 1; }
    systemd-analyze verify --man=no --recursive-errors=yes --root="$root" "${names[@]}" 2>&1
}

verify_on_host() { # UNIT_SOURCE STAGE
    local output rc=0 program
    mkdir -p "$2"
    stage_units "$1" "$2" || return 1
    mapfile -t names < <(find "$2" -maxdepth 1 -type f -printf '%p\n' | sort)
    ((${#names[@]})) || { echo "no units or drop-ins found"; return 1; }
    output=$(systemd-analyze verify --man=no "${names[@]}" 2>&1) || rc=$?
    if ((rc != 0)) && [[ -z $output ]]; then
        echo "systemd-analyze failed with status $rc and no message"
        return 1
    fi
    # The repo's programs may not be installed yet. Providing them is enough.
    for program in "${programs[@]}"; do
        output=$(grep -vE "Command [^ ]*/${program} is not executable" <<<"$output" || true)
    done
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
