#!/bin/bash
# Print the `systemd-analyze security` score after each hardening step.
# Fails if a step does not lower the score, or if the last one is above LIMIT.
#
# Usage: scores.sh [LIMIT]
# On EL8 this needs root and a running systemd, because its systemd-analyze
# can only score units that systemd has loaded.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

export LC_ALL=C # always a point in decimal numbers
limit=${1:-10}
# shellcheck source=/dev/null
release=$(. /etc/os-release && echo "${VERSION_ID%%.*}")
last=7
((release >= 9)) || last=6
if [[ $(systemd-analyze --help) == *--offline* ]]; then offline=yes; else offline=no; fi

if [[ $offline == yes ]]; then dir=$(mktemp -d); else dir=/run/systemd/system; mkdir -p "$dir"; fi
cleanup() {
    rm -f "$dir"/heartbeat-score-[0-7].service
    if [[ $offline == yes ]]; then rmdir "$dir"; else systemctl daemon-reload; fi
}
trap cleanup EXIT

score() { # STEP
    local name=heartbeat-score-$1.service output
    ./step.sh "$1" >"$dir/$name"
    if [[ $offline == yes ]]; then
        output=$(systemd-analyze security --no-pager --offline=true "$dir/$name" 2>&1)
    else
        systemctl daemon-reload
        output=$(systemd-analyze security --no-pager "$name" 2>&1)
    fi
    # systemd only warns about a misspelled directive, and then ignores it.
    if [[ $output == *"Unknown key"* || $output == *"Failed to parse"* ]]; then
        grep -E 'Unknown key|Failed to parse' <<<"$output" >&2
        return 1
    fi
    sed -nE 's/.*Overall exposure level for [^ ]+: ([0-9.]+) .*/\1/p' <<<"$output"
}

tenths() { echo $((10#${1/./})); }

echo "| Step | Score on EL$release |"
echo "|---|---|"
previous=
for ((step = 0; step <= last; step++)); do
    if ((step == 0)); then
        title="Before: chapter 2"
    else
        title=$(cat heartbeat-agent.service heartbeat-agent.service.d/hardening-el9.conf | sed -n "s/^# Step $step: //p")
    fi
    now=$(score "$step")
    [[ $now =~ ^[0-9]+\.[0-9]$ ]] || { echo "FAIL no score for step $step" >&2; exit 1; }
    echo "| $step. $title | $now |"
    if [[ -n $previous ]] && (($(tenths "$now") >= $(tenths "$previous"))); then
        echo "FAIL step $step does not lower the score" >&2
        exit 1
    fi
    previous=$now
done
if (($(tenths "$previous") > $(tenths "$(printf '%.1f' "$limit")"))); then
    echo "FAIL the final score $previous is above the limit of $limit" >&2
    exit 1
fi
