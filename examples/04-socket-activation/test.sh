#!/bin/bash
# Live test for this example. Changes the host's systemd, so it only runs
# where systemd is PID 1 and ALLOW_LIVE_TESTS=yes (see scripts/run-live.sh).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# shellcheck source=../../scripts/live-lib.sh
source ../../scripts/live-lib.sh
require_live_system

agent=heartbeat-agent.service
socket=heartbeat-healthz.socket
handler=heartbeat-healthz@.service
units=/etc/systemd/system
url=http://127.0.0.1:8080
tmp=$(mktemp -d)

cleanup() {
    local rc=$?
    if ((rc != 0)); then
        show_unit "$socket"
        show_unit "$agent"
        journalctl --no-pager -n 50 -u 'heartbeat-healthz@*' || true
    fi
    systemctl disable --now "$socket" 2>/dev/null || true
    systemctl stop "$agent" 'heartbeat-healthz@*' 2>/dev/null || true
    rm -f "$units/$socket" "$units/$handler" "$units/$agent" /usr/local/libexec/heartbeat-{agent,healthz}
    rm -rf "${units:?}/$socket.d" "${units:?}/$handler.d" "$tmp"
    systemctl daemon-reload
    systemctl reset-failed "$agent" "$socket" 2>/dev/null || true
    exit "$rc"
}
trap cleanup EXIT

fail() { echo "FAIL $*" >&2; exit 1; }

override() { # UNIT LINES   (replaces the previous override; empty removes it)
    rm -rf "${units:?}/$1.d"
    if [[ -n $2 ]]; then
        mkdir -p "$units/$1.d"
        printf '%b\n' "$2" >"$units/$1.d/test.conf"
    fi
    systemctl daemon-reload
}

# Sends one request and checks the status code and the body.
request() { # STATUS BODY CURL-ARGUMENTS...
    local status=$1 body=$2 got
    shift 2
    got=$(curl -sS --max-time 8 -o "$tmp/body" -w '%{http_code}' "$@") || fail "no answer to: $*"
    [[ $got == "$status" && $(<"$tmp/body") == "$body" ]] ||
        fail "$*: expected $status '$body', got $got '$(<"$tmp/body")'"
    echo "ok   $* answers $status $body"
}

# Sends nothing and prints whatever comes back until the connection closes.
read_reply() { timeout 8 bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080; cat <&3'; }

# Without --all: EL8 keeps the next copy loaded, but inactive, before it is needed.
handlers() { systemctl list-units --no-legend --plain 'heartbeat-healthz@*' | grep -c . || true; }
no_handlers() { [[ $(handlers) == 0 ]]; }

install -D -m 0755 -t /usr/local/libexec ../../agent/heartbeat-agent ../../agent/heartbeat-healthz
install -m 0644 ../02-restart-and-dependencies/heartbeat-agent.service "$socket" "$handler" "$units/"
systemctl daemon-reload
systemctl start "$agent"

echo "-- systemd listens, and nothing else runs"
systemctl enable --now "$socket"
expect "$socket" ActiveState active
expect "$socket" UnitFileState enabled
expect "$socket" Listen "127.0.0.1:8080 (Stream)"
expect "$socket" NAccepted 0
no_handlers || fail "a handler is running before any request"
echo "ok   no handler is running"

echo "-- a request starts a handler"
request 200 ok "$url/healthz"
expect "$socket" NAccepted 1
wait_for "the handler is gone afterwards" no_handlers
status=$(curl -sS --max-time 8 --head -o /dev/null -w '%{http_code}' "$url/healthz")
[[ $status == 200 ]] || fail "a HEAD request got $status"
echo "ok   a HEAD request answers 200"
request 404 "not found" "$url/nope"
request 405 "method not allowed" -X POST "$url/healthz"

echo "-- the answer is about the agent"
systemctl stop "$agent"
request 503 "heartbeat-agent.service is not active" "$url/healthz"
systemctl start "$agent"
request 200 ok "$url/healthz"

echo "-- the handler is not root"
override "$handler" '[Service]\nExecStart=\nExecStart=/usr/bin/id -u'
uid=$(read_reply)
[[ $uid =~ ^[0-9]+$ && $uid != 0 ]] || fail "expected an unprivileged user ID, got '$uid'"
echo "ok   the handler ran as user ID $uid"

echo "-- errors go to the journal, not to the client"
marker="oops-$RANDOM-$RANDOM"
noisy="[Service]\nExecStart=\nExecStart=/usr/bin/sh -c 'echo $marker >&2; echo reply'"
override "$handler" "$noisy"
[[ $(read_reply) == reply ]] || fail "the client should see only the reply"
in_journal() { journalctl --no-pager -o cat -u 'heartbeat-healthz@*' | grep -xF "$marker" >/dev/null; }
wait_for "the error is in the journal" in_journal
override "$handler" "$noisy\nStandardError=inherit"
[[ $(read_reply) == *"$marker"* ]] || fail "without StandardError=journal the client should see the error"
echo "ok   without StandardError=journal the client would see it"
override "$handler" ""

echo "-- slow clients"
wait_for "no handler is left over" no_handlers
timeout 30 bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080; sleep 30' &
silent=$!
timeout 30 bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080
    printf "GET /healthz HTTP/1.1\r\n" >&3
    while sleep 1; do printf "X-Slow: yes\r\n" >&3; done' 2>/dev/null &
trickle=$!
two_handlers() { [[ $(handlers) == 2 ]]; }
wait_for "two slow clients are connected" two_handlers
request 200 ok "$url/healthz"
wait_for "both slow clients have been cut off" no_handlers
kill "$silent" "$trickle" 2>/dev/null || true
wait "$silent" "$trickle" 2>/dev/null || true

echo "-- too many requests at once"
override "$socket" '[Socket]\nTriggerLimitIntervalSec=30\nTriggerLimitBurst=3'
systemctl restart "$socket"
for _ in {1..6}; do curl -s --max-time 2 -o /dev/null "$url/healthz" || true; done
wait_for "the socket gives up" has_state "$socket" failed
expect "$socket" Result trigger-limit-hit
override "$socket" ""
systemctl reset-failed "$socket"
systemctl restart "$socket"
request 200 ok "$url/healthz"

echo "-- stopping the socket closes the port"
systemctl stop "$socket"
rc=0
curl -s --max-time 2 -o /dev/null "$url/healthz" || rc=$?
((rc == 7)) || fail "expected the connection to be refused (curl status 7), got $rc"
echo "ok   the connection is refused"
