# 5. Hardening

Until now the agent has run as root. If someone found a way to take it over, they would own the machine. Yet all it does is print a line every few seconds. This chapter takes away everything it does not need, one step at a time, and checks that each step really blocks something.

Nothing in the agent changes. It is all done in the unit.

## The unit

[`heartbeat-agent.service`](../examples/05-hardening/heartbeat-agent.service) starts as the unit from [chapter 2](02-restart-and-dependencies.md), with these lines added to `[Service]`:

```ini
# Step 1: do not run as root
DynamicUser=yes

# Step 2: hide or write-protect files
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
UMask=0077

# Step 3: give up special privileges for good
NoNewPrivileges=yes
CapabilityBoundingSet=
RestrictSUIDSGID=yes

# Step 4: keep away from the kernel
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
PrivateUsers=yes
RestrictNamespaces=yes
RestrictRealtime=yes
LockPersonality=yes
MemoryDenyWriteExecute=yes

# Step 5: no network
PrivateNetwork=yes
RestrictAddressFamilies=AF_UNIX

# Step 6: allow only ordinary system calls
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources
SystemCallErrorNumber=EPERM
```

EL8 does not have the last group, so it lives in a drop-in, [`hardening-el9.conf`](../examples/05-hardening/heartbeat-agent.service.d/hardening-el9.conf), which you install only on EL9 and later:

```ini
# Step 7: protections that need EL9 or later
[Service]
ProtectKernelLogs=yes
ProtectClock=yes
ProtectHostname=yes
ProtectProc=invisible
ProcSubset=pid
```

Older systemd versions ignore directives they do not know, with only a warning in the journal. Keeping them in a separate file makes it plain which machines have less protection.

## Try it

Install it with the commands in the example's [README](../examples/05-hardening/README.md), then:

```bash
systemd-analyze security heartbeat-agent.service
```

This lists every protection systemd knows about, whether the service uses it, and an overall score from 0 (locked down) to 10 (wide open).

## The score after each step

| Step | EL8 | EL9 | EL10 |
|---|---|---|---|
| 0. Before: chapter 2 | 9.6 | 9.6 | 9.4 |
| 1. Do not run as root | 8.1 | 8.4 | 8.2 |
| 2. Hide or write-protect files | 7.3 | 7.7 | 7.5 |
| 3. Give up special privileges for good | 5.0 | 5.4 | 5.3 |
| 4. Keep away from the kernel | 3.3 | 3.9 | 3.7 |
| 5. No network | 2.1 | 2.7 | 2.6 |
| 6. Allow only ordinary system calls | 0.4 | 1.0 | 0.8 |
| 7. Protections that need EL9 or later | not available | 0.5 | 0.4 |

**The score counts which options are set. It does not say whether a service is secure.** It knows nothing about bugs in your program or what data it handles.

The table shows this well. EL8 ends with a better score than EL9, although it has **less** protection: its systemd has never heard of the options in step 7, so it does not count them as missing. Compare scores only on the same release.

Use the score to find options you missed, not as a goal. A web server that opens its own port cannot reach 0.5, because it needs the network, and that is fine.

## What each step does

All of these are described in [systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html).

**1. Do not run as root.** This is the step that matters most. `DynamicUser=yes` runs the service as a user that exists only while it runs, so there is no account to create or clean up. If several services must share files, create an ordinary system user and set `User=` instead.

systemd itself still reads the settings file, before it switches user. The file can therefore be readable by root only, and the service still gets its values.

**2. Files.** `ProtectSystem=strict` makes the whole file system read-only for the service, except `/dev`, `/proc` and `/sys`, which other lines cover. `ProtectHome=yes` hides home directories. `PrivateTmp=yes` and `PrivateDevices=yes` give it its own empty `/tmp` and a `/dev` with only harmless devices. `DynamicUser=yes` already implies some of this, but writing it down keeps the protection if you later switch to `User=`.

If your program stores data, add `StateDirectory=myapp`. systemd creates `/var/lib/myapp`, gives it to the service and leaves it writable.

**3. Privileges.** Root's powers are divided into capabilities, such as changing the clock or loading drivers. `CapabilityBoundingSet=` is the upper limit of what the service could ever be given, and an empty value means none. `NoNewPrivileges=yes` stops programs like `sudo` from raising its rights. `DynamicUser=yes` already implies that one and `RestrictSUIDSGID=yes`. They are written out for the same reason as in step 2.

**4. The kernel.** These make kernel settings read-only and block features that ordinary programs never use but attacks often do. Be careful with `MemoryDenyWriteExecute=yes`: programs that generate code while running, such as Java and Node.js, do not work with it.

`PrivateUsers=yes` cuts the service off from the machine's capabilities completely. A service that needs one, for example `CAP_NET_BIND_SERVICE` to open a port below 1024, must leave it out and list the capability in both `CapabilityBoundingSet=` and `AmbientCapabilities=`. [Socket activation](04-socket-activation.md) avoids the problem, because systemd opens the port.

**5. Network.** The agent does not use the network, so `PrivateNetwork=yes` gives it an empty one. `AF_UNIX` still allows local sockets, which logging tools need. If your program uses the network, leave out `PrivateNetwork=yes` and use `RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6`.

**6. System calls.** These are the requests a program makes to the kernel. `@system-service` is a ready-made list that suits most services, and the second line removes two groups from it. With `SystemCallErrorNumber=EPERM`, a blocked call fails with "Operation not permitted". Without it, the program is killed on the spot.

**7. EL9 and later.** These hide the kernel log, protect the clock and host name, and hide other users' processes. On EL8 the service can still list every process on the machine. `ProcSubset=pid` also hides files such as `/proc/meminfo`, which many larger programs read, so it is the first one to drop if yours fails.

## Hardening your own service

1. Add one step at a time, restart, and **use** the service. Some failures appear only when a certain feature runs.
2. If it breaks, the last step you added is the cause. Remove its lines one by one to find which.
3. Leave out what your program really needs, and write a comment saying why.

## When it goes wrong

| What you see | Likely cause |
|---|---|
| `status=217/USER` | The user in `User=` does not exist |
| `status=226/NAMESPACE` | A file or directory that the sandbox needs is missing, such as a path in `ReadWritePaths=` |
| `status=31/SYS` | The program used a blocked system call, and `SystemCallErrorNumber=` is not set |
| `Read-only file system` | `ProtectSystem=strict`. Use `StateDirectory=`. For an existing directory use `ReadWritePaths=`, and make sure the service's user may write there |
| `Operation not permitted` | Often the system call filter or a missing capability |
| `Address family not supported by protocol` | `RestrictAddressFamilies=` lacks the kind of socket the program uses |
| A file in `/tmp` is missing | `PrivateTmp=yes`. The service sees its own `/tmp` |

## What was tested

CI checks on AlmaLinux 8, 9 and 10 that the hardened agent still starts, reads a settings file that only root can open, logs, restarts after a crash and stops cleanly. It also runs a small [probe](../examples/05-hardening/probe.sh) inside the sandbox at every step. Each action has to work before its step and fail from that step on:

| Step | What it blocks |
|---|---|
| 1 | Reading `/etc/shadow` |
| 2 | Reading a file in `/home` that anyone may read |
| 3 | Having any capabilities within its upper limit |
| 4 | Seeing the machine's real user IDs |
| 5 | Connecting to a port on the same machine |
| 6 | Changing its own priority |
| 7 | Seeing other users' processes (EL9 and EL10) |

This proves one effect per step, not every directive. SELinux is not tested. The tests run in containers on GitHub's kernel, which is newer than the ones EL ships.
