# Example 6: logging with journald

Explained in [chapter 6](../../docs/06-journald.md). Run these commands from this directory on AlmaLinux 8, 9 or 10. First install the hardened agent from [example 5](../05-hardening/README.md): this example adds a drop-in to it.

Switch the agent to structured logging:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -D -m 0644 heartbeat-agent.service.d/logging.conf /etc/systemd/system/heartbeat-agent.service.d/logging.conf
sudo systemctl daemon-reload
sudo systemctl restart heartbeat-agent.service
```

Find its messages. [`recipes.txt`](recipes.txt) has more commands to try; put `sudo` in front of each.

```bash
sudo journalctl HEARTBEAT_EVENT=beat
```

Go back to plain logging:

```bash
sudo rm /etc/systemd/system/heartbeat-agent.service.d/logging.conf
sudo systemctl daemon-reload
sudo systemctl restart heartbeat-agent.service
```

## Keep logs across reboots

This changes the whole machine, not only the agent:

```bash
sudo install -D -m 0644 journald-persistent.conf /etc/systemd/journald.conf.d/persistent.conf
sudo systemctl restart systemd-journald
sudo journalctl --flush
```

To undo it, remove the file and restart `systemd-journald`. Logs already stored in `/var/log/journal` stay there, and journald keeps using that directory for as long as it exists.

`test.sh` checks all of this and runs every recipe. It runs only in a throwaway machine or container with systemd as PID 1.
