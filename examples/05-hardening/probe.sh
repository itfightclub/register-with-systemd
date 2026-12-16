#!/bin/bash
# Try one action per hardening step and print "NAME allowed" or "NAME blocked".
# test.sh runs this as a service, inside the sandbox of each step.
exec 2>/dev/null

try() { # NAME COMMAND...
    local name=$1
    shift
    if "$@" >/dev/null; then echo "$name allowed"; else echo "$name blocked"; fi
}

read_shadow()      { head -c 1 /etc/shadow; }
read_home()        { cat /home/heartbeat-probe/file; }
keep_capabilities(){ [[ $(awk '/^CapBnd:/ { print $2 }' /proc/self/status) != 0000000000000000 ]]; }
see_all_users()    { awk '{ n += $3 } END { exit !(n > 1000) }' /proc/self/uid_map; }
connect()          { : 3<>/dev/tcp/127.0.0.1/8099; }
change_priority()  { [[ $(nice -n 5 nice) == 5 ]]; }
see_other_process() { [[ -d /proc/1 ]]; }

# The bounding set checked here is the upper limit of what a process can be given.
try read-shadow read_shadow
try read-home read_home
try keep-capabilities keep_capabilities
try see-all-users see_all_users
try connect connect
try change-priority change_priority
try see-other-process see_other_process
