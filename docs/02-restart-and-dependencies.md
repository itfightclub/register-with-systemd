# 2. Restarts, dependencies and settings

The service from [chapter 1](01-minimal-service.md) stays down if it crashes, and changing its settings means editing the script. This chapter makes it recover by itself, stop trying when recovery is hopeless, read its settings from a file, and start in the right order with other services.

## The unit

[`heartbeat-agent.service`](../examples/02-restart-and-dependencies/heartbeat-agent.service):

```ini
[Unit]
Description=Heartbeat agent
Documentation=https://github.com/itfightclub/register-with-systemd
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
EnvironmentFile=-/etc/sysconfig/heartbeat-agent
ExecStart=/usr/local/libexec/heartbeat-agent
Restart=on-failure
RestartSec=2
RestartPreventExitStatus=78

[Install]
WantedBy=multi-user.target
```

It still runs as root, as in chapter 1. Chapter 5 changes that.

## Try it

Install it with the commands in the example's [README](../examples/02-restart-and-dependencies/README.md), then crash it:

```bash
sudo systemctl kill --signal=KILL heartbeat-agent.service
systemctl status heartbeat-agent.service
```

For about two seconds the status is `activating (auto-restart)`. Then the service is `active` again, with a new process ID.

## Restarting

- **`Restart=on-failure`** restarts the service if it exits with an error, is killed by a signal such as SIGKILL, or times out. It leaves the service alone after a clean exit. `Restart=always` restarts after a clean exit too, which suits a program that should never finish. Neither one fights you: after `systemctl stop`, the service stays stopped. ([systemd.service](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html))
- **`RestartSec=2`** is the pause before each restart. The default is a tenth of a second, which gives whatever caused the crash little time to clear.
- **`RestartPreventExitStatus=78`** lists exit codes that should not lead to a restart. The agent exits with 78 when its settings are invalid. Trying again cannot fix a typo, so the service fails at once. The reason is in the log, just above systemd's own messages.

### Knowing when to give up

`StartLimitIntervalSec=60` and `StartLimitBurst=5` allow five starts in 60 seconds. After that, systemd stops trying and the service is `failed`. ([systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html))

Two details are easy to miss:

- **Set the limit and the pause together.** The default limit is five starts in 10 seconds. With `RestartSec=5`, only about two starts fit into 10 seconds, so the limit is never reached and a broken service restarts forever. To be caught, all the starts must fit inside the interval, counting both the pause and the time the program runs before each crash. Here that means a program that survives more than about ten seconds each time is restarted forever, which may be what you want.
- **These two lines belong in `[Unit]`,** although they look like service settings. In `[Service]`, systemd ignores `StartLimitIntervalSec=` with a warning.

The limit counts manual starts as well. Once you have fixed the cause, clear the counter:

```bash
sudo systemctl reset-failed heartbeat-agent.service
sudo systemctl start heartbeat-agent.service
```

## Settings in a file

On Enterprise Linux, settings for a service usually live in `/etc/sysconfig`. The example's file holds one:

```ini
HEARTBEAT_INTERVAL=5
```

`EnvironmentFile=` passes each line to the program as an environment variable. The `-` in front of the path means a missing file is fine, so the program needs its own defaults. Without the `-`, a missing file stops the service from starting. ([systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html))

- **After changing the file, restart the service.** `daemon-reload` is only for changes to the unit.
- **It is not a shell script.** Write `NAME=value`, without `export`. `$OTHER` and `$(command)` are not expanded.
- **It is not a good place for secrets.** Environment variables are passed on to every program the service runs, and they leak easily into logs and crash reports.

## Depending on other services

systemd treats two questions separately, and most mistakes come from answering only one:

| Question | Directive |
|---|---|
| Should the other unit be started too? | `Wants=` or `Requires=` |
| Must this one wait for it? | `After=` |

`After=` alone starts nothing. `Wants=` or `Requires=` alone starts both at the same time. Usually you need one of each. ([systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html))

The example includes a pretend database that always fails after two seconds, and three services that depend on it:

| Service | Directives | What happens when the database fails |
|---|---|---|
| `demo-requires` | `Requires=` and `After=` | It is not started |
| `demo-wants` | `Wants=` and `After=` | It starts once the database has failed |
| `demo-requires-unordered` | `Requires=` only | It is already running by then, and keeps running |

The last row is the surprising one: without `After=`, `Requires=` does not protect you from a dependency that fails to start.

**Prefer `Wants=`**, and let your program cope with a dependency that is missing for a while. It has to anyway, because the other service can also fail later. `Requires=` has a side effect as well: deliberately stopping the other unit stops yours too.

A common real case is a program that needs the network to be up when it starts:

```ini
[Unit]
Wants=network-online.target
After=network-online.target
```

`network.target` is not enough for this, because it does not wait for a working connection. The agent does not use the network, so its unit leaves this out.

## When it goes wrong

| What you see | Likely cause |
|---|---|
| `Start request repeated too quickly` | The start limit was reached. The real error is further up in `journalctl -u`. Fix it, then use `reset-failed` |
| The service restarts forever | The start limit is never reached. Add `RestartSec=` to the time the program runs before crashing, multiply by the number of starts, and compare that with the interval |
| `status=78/CONFIG` in the journal, or `status=78` in `systemctl status` | A setting is invalid. The agent's own message in the journal says which |
| `Failed to load environment files` | The file is missing and its path has no leading `-` |
| `Dependency failed for ...` | A unit named in `Requires=` did not start. Check that unit, not this one |

## What was tested

CI checks on AlmaLinux 8, 9 and 10 that:

- the service comes back after SIGKILL, and stays down after `systemctl stop`
- systemd gives up after exactly five starts, then refuses a manual start until `reset-failed`
- a changed setting takes effect after a restart, a missing file is allowed, and an invalid setting is not retried
- the three dependency examples behave as the table says

Not tested: `network-online.target`, and what happens when a running dependency is stopped. Those descriptions rest on the man pages.
