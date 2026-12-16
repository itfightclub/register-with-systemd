# 6. Logging with journald

The agent's output has gone to the journal since chapter 1, without any setup. This chapter makes it easier to search: first with commands that work for any service, then with fields of your own.

## Finding things

These work for every service. Put `sudo` in front, or join the `systemd-journal` group, to see all of the machine's logs. ([journalctl](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html))

Recent messages from one service, or everything since the last boot:

```bash
journalctl -u heartbeat-agent.service --since "10 minutes ago"
journalctl -u heartbeat-agent.service -b
```

The last 20 messages with a certain name, called the identifier:

```bash
journalctl -t heartbeat-agent -n 20
```

Only warnings and worse, from the whole machine:

```bash
journalctl -p warning -b
```

Messages that contain some text:

```bash
journalctl -t heartbeat-agent -g "heartbeat 2"
```

Add `-f` to any of these to follow new messages as they arrive.

## Log levels for free

`-p warning` is useful only if your program says which messages are warnings. The easiest way is to start a line with a number in angle brackets:

```bash
echo "<4>disk almost full"
```

journald removes the prefix and stores the line as a warning. `<3>` is an error, `<4>` a warning and `<6>` ordinary information, which is the default. This works for anything a service prints, in any language. ([sd-daemon](https://www.freedesktop.org/software/systemd/man/latest/sd-daemon.html))

## Fields of your own

A journal entry is more than a line of text. It is a set of fields, such as `MESSAGE`, `PRIORITY` and `_SYSTEMD_UNIT`. You can add your own and search by them, instead of picking apart text with `grep`.

### Without changing the program

`LogExtraFields=` in the unit adds a field to everything the service prints:

```ini
[Service]
LogExtraFields=HEARTBEAT_SITE=lab
```

`journalctl HEARTBEAT_SITE=lab` then finds it. ([systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html))

### A different value for each message

For that the program has to talk to journald directly. Most languages have a library for it. In Bash, the `logger` command does it, with one `NAME=value` on each line:

```bash
printf '%s\n' "MESSAGE=heartbeat 2" PRIORITY=6 SYSLOG_IDENTIFIER=heartbeat-agent \
    HEARTBEAT_EVENT=beat HEARTBEAT_COUNT=2 | logger --journald
```

The agent does this when `HEARTBEAT_LOG=journal` is set. A drop-in turns it on for the hardened service from [chapter 5](05-hardening.md), without touching its unit file. [`logging.conf`](../examples/06-journald/heartbeat-agent.service.d/logging.conf):

```ini
# Send the agent's messages to the journal with searchable fields
[Service]
Environment=HEARTBEAT_LOG=journal
# Signal only the agent on stop, not the helper that sends its last message
KillMode=mixed
```

`KillMode=mixed` matters here. On stop, systemd normally signals **every** process of the service, including helpers that the program starts while it is shutting down. The agent's last message is sent by such a helper, so it was sometimes lost. With `mixed`, only the main process gets the signal, and anything left over is killed once it has exited. ([systemd.kill](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html))

Install it as the example's [README](../examples/06-journald/README.md) describes. Then search by event:

```bash
journalctl HEARTBEAT_EVENT=start
```

Two values for the **same** field mean "either":

```bash
journalctl HEARTBEAT_EVENT=start HEARTBEAT_EVENT=stop
```

**Different** fields mean "both":

```bash
journalctl HEARTBEAT_EVENT=beat HEARTBEAT_COUNT=2
```

List every value a field has had:

```bash
journalctl -F HEARTBEAT_EVENT
```

See everything that is stored with an entry, or hand it to another program as JSON:

```bash
journalctl -t heartbeat-agent -n 1 -o verbose
journalctl -t heartbeat-agent -n 1 -o json --output-fields=MESSAGE,HEARTBEAT_COUNT
```

### Rules for fields

- **Names** use capital letters, digits and underscores. Start yours with the name of your program, so they do not clash with others.
- **Names that start with an underscore are trusted.** journald sets them itself, and drops any that a program sends. So `_UID` shows who really wrote an entry, while `SYSLOG_IDENTIFIER` is only what the sender claims.
- **Never put outside text straight into `logger --journald`.** Every line becomes a field, so a line break in the text lets someone add fields of their own, or makes `logger` reject the whole message.
- **Do not log secrets.** Everyone who may read the journal can see them.

### Why `-u` can miss messages

journald works out which service sent a message by looking up the sending process. `logger` runs for an instant, and may be gone before journald looks. The message is stored, but not linked to the service, so `journalctl -u` does not show it.

Search for such messages with `-t` or by one of your own fields. Programs that print their messages, or that stay running and use a library, do not have this problem. For a Bash script, printing plain lines is the better choice unless you need the fields.

## Keeping logs after a reboot

On EL8, EL9 and EL10 the journal is kept in memory by default and is lost at reboot. This file keeps it on disk. [`journald-persistent.conf`](../examples/06-journald/journald-persistent.conf):

```ini
# Keep logs across reboots, and limit the space they use
[Journal]
Storage=persistent
SystemMaxUse=500M
```

Install it in `/etc/systemd/journald.conf.d/` with the commands in the README. Without `SystemMaxUse=`, the journal may use up to 10% of the disk, but no more than 4 GB. To see how much it uses now:

```bash
journalctl --disk-usage
```

([journald.conf](https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html))

## When it goes wrong

| What you see | Likely cause |
|---|---|
| `journalctl` shows nothing, or only your own messages | Use `sudo`, or join the `systemd-journal` group |
| Messages appear with `-t` but not with `-u` | A short-lived process sent them, as explained above |
| A field is missing | Its name has lower-case letters or starts with an underscore |
| Output arrives late, in bursts | The program holds back its output when it is not writing to a terminal. Look for an option to turn buffering off, such as `python3 -u` |
| `Suppressed ... messages` | The service logged too much at once. The limit is 10,000 messages in 30 seconds, or several times that when the journal has plenty of free space. Log less, or raise `LogRateLimitBurst=` in its unit |

## What was tested

CI checks on AlmaLinux 8, 9 and 10 that:

- every `journalctl` command in this chapter finds something
- the hardened agent can send structured entries, and fields find exactly the right ones
- `<4>` makes a warning, and `LogExtraFields=` adds a field
- journald ignores a forged `_UID`
- 50 messages from short-lived processes can all be found by their own field
- without `/var/log/journal`, logs stay in memory, and with the file above they are stored on disk

Not tested: a real reboot, the size limit, the rate limit, and how often the last message would be lost without `KillMode=mixed`.
