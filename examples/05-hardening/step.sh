#!/bin/bash
# Print the hardened unit as it looks after step N (0 to 7).
# Step 0 is the unit from chapter 2. Step 7 adds the drop-in for EL9 and later.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

[[ ${1:-} =~ ^[0-7]$ ]] || { echo "usage: ${0##*/} 0-7" >&2; exit 64; }

awk -v last="$1" '
    /^# Step [0-9]+:/ { step = $3 + 0 }
    /^\[Install\]/    { step = 0 }
    step <= last' heartbeat-agent.service
if (($1 == 7)); then cat heartbeat-agent.service.d/hardening-el9.conf; fi
