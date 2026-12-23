#!/bin/bash
# Scenario 4: with a wrong token the registration fails at once, without
# retrying, and systemd refuses to start the agent. Fixing the token and
# starting the agent then registers it.
#
# The wrong token is in place before the install, so rpm keeps it and puts
# the packaged token next to it as token.rpmnew (%config(noreplace)).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." || exit 1
# shellcheck source=../../../scripts/live-lib.sh
. scripts/live-lib.sh
require_live_system
rc=0
check() { "$@" || rc=1; }
token=/etc/fake-edr-register/token

install -d -m 0755 /etc/fake-edr-register
printf 'd3JvbmctdG9rZW4=\n' >"$token"
chmod 0600 "$token"
use_repo register-with-systemd good
cursor=$(journal_cursor)
if out=$(dnf_only register-with-systemd install 'fake-edr-register-1.0.0-1.*' 2>&1); then
    ok "dnf installed fake-edr-register"
else
    fail "dnf install fake-edr-register:"
    printf '%s\n' "$out" >&2
    exit 1
fi
if [[ -f $token.rpmnew && $(cat "$token") == d3JvbmctdG9rZW4= ]]; then
    ok "rpm kept the wrong token and wrote token.rpmnew"
else
    fail "expected the wrong token in place and token.rpmnew next to it"
    exit 1
fi

check wait_for "the registration service failed" has_state fake-edr-register.service failed
check expect_prop fake-edr-register.service ExecMainStatus 3
events=$(register_events_since "$cursor" | tr '\n' ' ')
if [[ $events == "rejected " ]]; then ok "journal: rejected, with no retry"; else fail "journal: expected rejected only, got: ${events:-nothing}"; show_register_entries "$cursor"; rc=1; fi
if [[ -e /var/lib/fake-edr-register/registered ]]; then fail "a marker was written"; rc=1; else ok "no marker"; fi

if out=$(systemctl start fake-edr.service 2>&1); then
    fail "systemctl start fake-edr succeeded with a rejected token"
    rc=1
elif [[ $out == *ependency* ]]; then
    ok "systemctl start fake-edr fails on the dependency"
else
    fail "systemctl start fake-edr failed, but not on the dependency: $out"
    rc=1
fi
check expect_prop fake-edr.service ActiveState inactive
if status_json >/dev/null; then fail "the agent answers on $status_url"; rc=1; else ok "the agent is not running"; fi

echo "-- fix the token and start the agent"
cp "$token.rpmnew" "$token" && rm "$token.rpmnew"
systemctl reset-failed fake-edr-register.service
if out=$(systemctl start fake-edr.service 2>&1); then ok "systemctl start fake-edr"; else fail "systemctl start fake-edr: $out"; rc=1; fi
check expect_prop fake-edr-register.service ActiveState active
check wait_for "the agent reports registered=true" status_is '.registered == true'
if [[ $(stat -c '%a %U:%G' "$token") == "600 root:root" ]]; then ok "the token is still root:root 0600"; else fail "token: $(stat -c '%a %U:%G' "$token")"; rc=1; fi
agent_id >/var/tmp/expected-agent-id
exit "$rc"
