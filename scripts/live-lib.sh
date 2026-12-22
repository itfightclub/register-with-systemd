#!/bin/bash
# Helpers shared by the live tests. Source this file; do not run it.
# Every check prints "ok   ..." or "FAIL ..." and returns 0 or 1.

# shellcheck disable=SC2034 # used by the tests that source this file
artifacts=/srv/register-with-systemd
status_url=http://127.0.0.1:47800/status

require_live_system() {
    if [[ $(cat /proc/1/comm) != systemd || ${ALLOW_LIVE_TESTS:-} != yes ]]; then
        echo "refusing to run: needs systemd as PID 1 and ALLOW_LIVE_TESTS=yes" >&2
        exit 77
    fi
}

ok() { echo "ok   $*"; }
fail() {
    echo "FAIL $*" >&2
    return 1
}

prop() { # UNIT PROPERTY
    systemctl show --value -p "$2" "$1"
}

expect_prop() { # UNIT PROPERTY VALUE
    local got
    got=$(prop "$1" "$2")
    [[ $got == "$3" ]] || { fail "$1 $2: expected $3, got $got"; return 1; }
    ok "$1 $2=$3"
}

has_state() { # UNIT STATE
    [[ $(prop "$1" ActiveState) == "$2" ]]
}

expect_enabled() { # UNIT enabled|disabled
    local got
    got=$(systemctl is-enabled "$1" 2>/dev/null || true)
    [[ $got == "$2" ]] || { fail "$1 is-enabled: expected $2, got ${got:-nothing}"; return 1; }
    ok "$1 is $2"
}

wait_for() { # DESCRIPTION COMMAND...   (tries for WAIT_SECONDS, default 30)
    local what=$1 i
    shift
    for ((i = 0; i < ${WAIT_SECONDS:-30} * 2; i++)); do
        if "$@" >/dev/null 2>&1; then ok "$what"; return 0; fi
        sleep 0.5
    done
    fail "$what (waited ${WAIT_SECONDS:-30}s)"
}

# The agent's /status document, or nothing if it does not answer.
status_json() {
    curl -fsS --max-time 5 "$status_url" 2>/dev/null
}

# True if the status document makes the jq expression true.
status_is() { # JQ-EXPRESSION
    status_json | jq -e "$1" >/dev/null
}

# True if process PID wrote a journal entry with all the FIELD=VALUE matches.
# Matching on the PID means output from an earlier run cannot satisfy a test.
journal_has() { # PID FIELD=VALUE...
    local pid=$1
    shift
    [[ -n $(journalctl --no-pager -q -o cat "_PID=$pid" "$@") ]]
}

# Write a dnf repository file for one of the repositories run-live.sh built.
use_repo() { # ID good|unsigned|tampered
    sed -e "s/^\[register-with-systemd\]/[$1]/" -e "s|/repo/good|/repo/$2|" \
        tests/fixtures/register-with-systemd.repo >"/etc/yum.repos.d/$1.repo"
}

# dnf restricted to one repository, so the test never depends on the internet.
dnf_only() { # ID DNF-ARGS...
    local id=$1
    shift
    dnf -y --disablerepo='*' --enablerepo="$id" "$@"
}

show_unit() { # UNIT   (for diagnosing a failed test)
    systemctl status --no-pager "$1" || true
    journalctl --no-pager -n 50 -u "$1" || true
}
