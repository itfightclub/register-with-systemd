# Example 4: a health check through socket activation

Explained in [chapter 4](../../docs/04-socket-activation.md). Run these commands from this directory on AlmaLinux 8, 9 or 10. Port 8080 must be free.

Install the agent from example 2, if it is not running already:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 ../02-restart-and-dependencies/heartbeat-agent.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-agent.service
```

Install the health check, and enable only the socket:

```bash
sudo install -m 0755 ../../agent/heartbeat-healthz /usr/local/libexec/heartbeat-healthz
sudo install -m 0644 heartbeat-healthz.socket heartbeat-healthz@.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now heartbeat-healthz.socket
```

Try it:

```bash
curl -i http://127.0.0.1:8080/healthz          # 200 ok
sudo systemctl stop heartbeat-agent.service
curl -i http://127.0.0.1:8080/healthz          # 503, the agent is down
sudo systemctl start heartbeat-agent.service
```

Remove the health check:

```bash
sudo systemctl disable --now heartbeat-healthz.socket
sudo rm /etc/systemd/system/heartbeat-healthz.socket /etc/systemd/system/heartbeat-healthz@.service
sudo rm /usr/local/libexec/heartbeat-healthz
sudo systemctl daemon-reload
```

To remove the agent as well, see [example 2](../02-restart-and-dependencies/README.md).

`test.sh` checks all of this and more. It runs only in a throwaway machine or container with systemd as PID 1.
