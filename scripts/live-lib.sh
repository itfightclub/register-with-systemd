#!/bin/bash
# Helpers shared by every example's test.sh. Source this file; do not run it.

require_live_system() {
    if [[ $(cat /proc/1/comm) != systemd || ${ALLOW_LIVE_TESTS:-} != yes ]]; then
        echo "refusing to run: needs systemd as PID 1 and ALLOW_LIVE_TESTS=yes" >&2
        exit 77
    fi
}

prop() { # UNIT PROPERTY
    systemctl show --value -p "$2" "$1"
}

expect() { # UNIT PROPERTY VALUE
    local got
    got=$(prop "$1" "$2")
    if [[ $got != "$3" ]]; then
        echo "FAIL $1 $2: expected $3, got $got" >&2
        return 1
    fi
    echo "ok   $1 $2=$3"
}

wait_for() { # DESCRIPTION COMMAND...   (tries for 15 seconds)
    local what=$1
    shift
    for _ in {1..30}; do
        if "$@"; then echo "ok   $what"; return 0; fi
        sleep 0.5
    done
    echo "FAIL $what" >&2
    return 1
}

# Match on the process ID, so output from an earlier run cannot satisfy a test.
logged() { # PID EXACT-LINE
    journalctl --no-pager -o cat "_PID=$1" | grep -xF -e "$2" >/dev/null
}

has_state() { # UNIT STATE
    [[ $(prop "$1" ActiveState) == "$2" ]]
}

show_unit() { # UNIT   (for diagnosing a failed test)
    systemctl status --no-pager "$1" || true
    journalctl --no-pager -n 50 -u "$1" || true
}
