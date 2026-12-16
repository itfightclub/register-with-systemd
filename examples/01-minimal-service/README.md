# Example 1: a minimal service

Explained in [chapter 1](../../docs/01-minimal-service.md). Run these commands from this directory on AlmaLinux 8, 9 or 10.

Install and start:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-agent.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-agent.service
```

Watch it:

```bash
systemctl status heartbeat-agent.service
sudo journalctl -u heartbeat-agent.service -f
```

Remove it:

```bash
sudo systemctl disable --now heartbeat-agent.service
sudo rm /etc/systemd/system/heartbeat-agent.service /usr/local/libexec/heartbeat-agent
sudo systemctl daemon-reload
```

`test.sh` installs the example, checks that it starts, logs and stops cleanly, then removes it. It runs only in a throwaway machine or container with systemd as PID 1.
