# Example 5: hardening

Explained in [chapter 5](../../docs/05-hardening.md). Run these commands from this directory on AlmaLinux 8, 9 or 10. They replace the `heartbeat-agent.service` from an earlier example.

Install the hardened agent:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-agent.service /etc/systemd/system/
```

**On EL9 and EL10 only**, add the newer protections:

```bash
sudo install -D -m 0644 heartbeat-agent.service.d/hardening-el9.conf /etc/systemd/system/heartbeat-agent.service.d/hardening-el9.conf
```

Start it, and see its score:

```bash
sudo systemctl daemon-reload
sudo systemctl enable heartbeat-agent.service
sudo systemctl restart heartbeat-agent.service
systemd-analyze security heartbeat-agent.service
```

On EL9 and EL10, `./scores.sh` prints the score after each step without installing anything. On EL8 it needs `sudo`, because it has to load each step into systemd for a moment.

Remove it:

```bash
sudo systemctl disable --now heartbeat-agent.service
sudo rm -f /etc/systemd/system/heartbeat-agent.service.d/hardening-el9.conf
sudo rmdir --ignore-fail-on-non-empty /etc/systemd/system/heartbeat-agent.service.d
sudo rm /etc/systemd/system/heartbeat-agent.service /usr/local/libexec/heartbeat-agent
sudo systemctl daemon-reload
```

On EL8 the `rmdir` command reports that the directory does not exist, which is fine.

`test.sh` runs [`probe.sh`](probe.sh) inside the sandbox of every step to check that each one blocks something. It runs only in a throwaway machine or container with systemd as PID 1.
