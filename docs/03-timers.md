# 3. Timers instead of cron

You have a job to run on a schedule: a backup, a report, a cleanup. Cron can do it, but its output goes to mail that nobody reads, and a machine that was off at the scheduled time skips the run. This chapter runs the job as a systemd service started by a timer, so it is logged and controlled like everything else.

## The units

A timer needs two files. The service says **what** to run, and the timer says **when**.

[`heartbeat-once.service`](../examples/03-timers/heartbeat-once.service):

```ini
[Unit]
Description=Heartbeat agent, one run
Documentation=https://github.com/itfightclub/register-with-systemd

[Service]
Type=oneshot
ExecStart=/usr/local/libexec/heartbeat-agent --once
TimeoutStartSec=5min
```

[`heartbeat-once.timer`](../examples/03-timers/heartbeat-once.timer):

```ini
[Unit]
Description=Run the heartbeat agent every 15 minutes
Documentation=https://github.com/itfightclub/register-with-systemd

[Timer]
OnCalendar=*:0/15
Persistent=true

[Install]
WantedBy=timers.target
```

With `--once`, the agent logs one heartbeat and exits. The job still runs as root, as in the earlier chapters. Chapter 5 changes that.

## Try it

From `examples/03-timers`:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-once.service heartbeat-once.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-once.timer
```

**Enable the timer, not the service.** The service has no `[Install]` section, because only the timer should start it.

```bash
systemctl list-timers heartbeat-once.timer
```

This shows when the timer will next start the job, and when it last did. Manual runs are not listed. You do not have to wait to try the job itself:

```bash
sudo systemctl start heartbeat-once.service
sudo journalctl -u heartbeat-once.service
```

That is a real advantage over cron: a manual run uses the same settings and the same log as a scheduled one.

## Why each directive is there

In the service ([systemd.service](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html)):

- **`Type=oneshot`** is for a program that does its work and exits. The service counts as "starting" until the program ends, so `systemctl start` waits for it and reports failure.
- **`TimeoutStartSec=5min`** stops a run that takes too long. One-shot services have **no time limit by default**, which matters more than it seems: see [below](#one-run-at-a-time).

In the timer ([systemd.timer](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html)):

- **`OnCalendar=*:0/15`** means every hour, at minute 0 and every 15 minutes after it.
- **`Persistent=true`** remembers the last run on disk. If the machine was off at a scheduled time, the job runs once when the timer next starts, however many runs were missed.
- **`WantedBy=timers.target`** starts the timer at boot.
- There is no line naming the service. A timer starts the service with the same name unless `Unit=` says otherwise.

## Writing a schedule

| Cron | `OnCalendar=` |
|---|---|
| `*/15 * * * *` | `*:0/15` |
| `0 * * * *` | `hourly` |
| `30 2 * * *` | `*-*-* 02:30` |
| `0 9 * * 1-5` | `Mon..Fri 09:00` |
| `0 0 1 * *` | `monthly` |

Check an expression before you use it. This prints the full form and the next time it matches:

```bash
systemd-analyze calendar 'Mon..Fri 09:00'
```

- **Times are in the machine's time zone.** Add `UTC` to the end, as in `*-*-* 02:30 UTC`, to avoid surprises when the clocks change.
- **A run can start up to a minute late.** systemd groups timers together to save power. Set `AccuracySec=1s` if the exact moment matters.
- **If many machines share a schedule,** `RandomizedDelaySec=` spreads them out so they do not all contact the same server at once.

The full syntax is in [systemd.time](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html).

## One run at a time

If a run is still going when the next one is due, systemd does not start a second copy. With cron you would need a lock file for that. The run that was due is delayed, not skipped: it starts as soon as the current one ends, once, however many were missed. A job that always takes longer than its interval therefore runs back to back.

The other side of this is that **one stuck run blocks every later run**, and nothing reports an error. That is why the service sets `TimeoutStartSec=`. Choose a limit well above the longest normal run.

For the same reason, do not use `RemainAfterExit=yes` in a service started by a repeating timer. The service would stay active after the first run and never run again.

## When a run fails

The timer carries on and tries again at the next scheduled time. Nobody is told. `systemctl --failed` lists the job only until its next successful run, so use `journalctl -u` to find older failures. To be told, set `OnFailure=` in the service's `[Unit]` section to start another unit that sends an alert.

To retry sooner than the next scheduled time, add `Restart=on-failure` and `RestartSec=` to the service, as in [chapter 2](02-restart-and-dependencies.md). One-shot services accept `on-failure`, but not `always`. **Set `StartLimitIntervalSec=` and `StartLimitBurst=` as well,** so that the retries come to an end. Until they do, the job does not count as failed, `OnFailure=` does not run, and the timer waits.

## When it goes wrong

| What you see | Likely cause |
|---|---|
| The job never runs | The service was enabled and not the timer. Check that `systemctl list-timers` shows it |
| It ran once and never again | The last run is still going, or the service uses `RemainAfterExit=yes`. Check `systemctl status` for the service |
| It runs at the wrong hour | The schedule uses the machine's time zone. Check `timedatectl` |
| A new schedule has no effect | Run `sudo systemctl daemon-reload`, then restart the timer |
| `OnCalendar=` in a drop-in adds a time and keeps the old one | Put an empty `OnCalendar=` line before the new one to clear the list |

## What was tested

CI checks on AlmaLinux 8, 9 and 10 that:

- the timer runs the job repeatedly, and the test never starts the job itself
- the next run of the unchanged timer falls on a quarter hour
- starting the timer does not run the job, unless a run was missed
- a missed run is caught up with `Persistent=true`, and not with `Persistent=false`
- a stuck run is not doubled, the time limit ends it, and the timer then carries on
- every `OnCalendar=` expression in the table is understood

To avoid waiting, the repeated runs use a five-second schedule, and the missed run is simulated by changing the date on the timer's record. Not tested: a real reboot, changes to the clocks, `OnFailure=`, `RandomizedDelaySec=`, `Restart=` in a one-shot service, and the delayed run after a long one. Those rest on the man pages and the systemd source.
