# 1. A minimal service

You have a program that should run all the time: start at boot, run in the background, log somewhere you can find it and stop when asked. This chapter does that with one short unit file. The rest of the guide builds on it.

The program is [`heartbeat-agent`](../agent/heartbeat-agent), a short Bash script that prints a line every five seconds. Replace it with your own program and the steps stay the same.

## The unit

[`heartbeat-agent.service`](../examples/01-minimal-service/heartbeat-agent.service):

```ini
[Unit]
Description=Heartbeat agent
Documentation=https://github.com/itfightclub/register-with-systemd

[Service]
ExecStart=/usr/local/libexec/heartbeat-agent

[Install]
WantedBy=multi-user.target
```

> **This service runs as root**, because a unit with no `User=` does. That is fine for a first look on a test machine. Chapter 5 removes that access, and you should do the same before running a real program this way.

## Try it

From `examples/01-minimal-service`:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-agent.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-agent.service
```

`daemon-reload` makes systemd read the new file. `enable --now` does two separate jobs: `enable` arranges for the service to start at boot, and `--now` starts it immediately.

Look at what it printed:

```bash
sudo journalctl -u heartbeat-agent.service -o cat
```

Among systemd's own messages you should see:

```text
starting, one heartbeat every 5s
heartbeat 1
heartbeat 2
```

Now stop it and look again. The last line from the agent is `stopping`.

```bash
sudo systemctl stop heartbeat-agent.service
```

The example's [README](../examples/01-minimal-service/README.md) has the commands to remove everything.

## Why each directive is there

- **`Description=`** is the name people see in `systemctl status` and the logs. Name the thing; "service" adds nothing. ([systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html))
- **`Documentation=`** is optional. It shows up in `systemctl status`, where whoever is fixing the service will be looking.
- **`ExecStart=`** is the program to run. Use an absolute path. This is not a shell command line, so pipes, `&&` and `>` do not work here. ([systemd.service](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html))
- **`WantedBy=multi-user.target`** is used only by `systemctl enable`. It links the service to the normal "system is up" stage of booting. Without an `[Install]` section the service can still be started by hand, but not enabled. ([systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html))

What is missing matters too:

- **No `Type=`.** The default here is `simple`: the process systemd starts is the service. Your program should stay in the foreground. Do not add `&` or turn it into a daemon.
- **No log file.** Standard output and standard error go to the journal by default. The journal itself is normally kept in memory and lost at reboot, unless `/var/log/journal` exists. [Chapter 6](06-journald.md) covers keeping it.
- **No PID file or stop script.** systemd tracks every process the service starts, and stops them all itself.

## Stopping cleanly

`systemctl stop` sends SIGTERM to the service's processes. If any are still running after a timeout, normally 90 seconds, it sends SIGKILL, which cannot be caught. ([systemd.kill](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html))

A program with nothing to clean up can ignore all this, because being ended by SIGTERM counts as a normal stop. If yours has work to finish or files to close, handle the signal:

```bash
trap stop TERM INT
```

There is a catch in Bash: a trap runs only once the current command finishes. A plain `sleep 5` would make `kill PID` wait up to five seconds. systemd's default hides this, because it signals the `sleep` as well. The agent runs `sleep` in the background and uses `wait`, which a signal can interrupt, so it stops promptly however it is signalled.

## When it goes wrong

Start with `systemctl status heartbeat-agent.service`, then `sudo journalctl -u heartbeat-agent.service -e`.

| What you see | Likely cause |
|---|---|
| `status=203/EXEC` | systemd could not run the program: wrong path, not executable, a script with no `#!` line, or a `#!` line naming an interpreter that does not exist. Windows line endings cause the last one |
| `systemctl start` succeeds, but the service has failed | With `Type=simple`, systemd does not wait to see whether the program really started. Always check the status. Adding `Type=exec` makes `start` report the failure, and it works on all three releases |
| A change to the unit has no effect | Run `sudo systemctl daemon-reload`, then restart the service |
| A directive seems to be ignored | It may be misspelled. systemd logs a warning and carries on. `systemd-analyze verify FILE` prints the warning, but exits 0, so read its output |
| `Permission denied`, though the file mode is right | Possibly SELinux. Install files with `install` or `cp`, not `mv`, which keeps the old label. `sudo restorecon -v /usr/local/libexec/heartbeat-agent` resets it |

If the program crashes, this service stays down. [Chapter 2](02-restart-and-dependencies.md) fixes that.

## What was tested

CI installs this example on AlmaLinux 8, 9 and 10. It checks that the service starts, that two heartbeats reach the journal, that it is enabled, and that on `systemctl stop` it handles the signal and exits with status 0. It also checks the difference between `Type=simple` and `Type=exec` when the program is missing. The unit is the same on all three.

Not tested: an actual reboot, and SELinux, which is not enforced in CI's containers.
