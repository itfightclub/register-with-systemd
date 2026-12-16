# Example 3: a timer instead of cron

Explained in [chapter 3](../../docs/03-timers.md). Run these commands from this directory on AlmaLinux 8, 9 or 10.

Install the job and its timer, and enable only the timer:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-once.service heartbeat-once.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-once.timer
```

See when it runs next, run the job once by hand, and read its log:

```bash
systemctl list-timers heartbeat-once.timer
sudo systemctl start heartbeat-once.service
sudo journalctl -u heartbeat-once.service
```

Remove it:

```bash
sudo systemctl disable --now heartbeat-once.timer
sudo rm /etc/systemd/system/heartbeat-once.{service,timer}
sudo rm -f /var/lib/systemd/timers/stamp-heartbeat-once.timer
sudo systemctl daemon-reload
```

Examples 1 and 2 use the same program. Remove it only if their service is gone too:

```bash
sudo rm /usr/local/libexec/heartbeat-agent
```

`test.sh` checks that the timer itself runs the job. It runs only in a throwaway machine or container with systemd as PID 1.
