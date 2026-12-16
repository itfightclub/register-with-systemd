# Example 2: restarts, dependencies and settings

Explained in [chapter 2](../../docs/02-restart-and-dependencies.md). Run these commands from this directory on AlmaLinux 8, 9 or 10.

## The agent

Install and start:

```bash
sudo install -D -m 0755 ../../agent/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo install -m 0644 heartbeat-agent.env /etc/sysconfig/heartbeat-agent
sudo install -m 0644 heartbeat-agent.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable heartbeat-agent.service
sudo systemctl restart heartbeat-agent.service   # also replaces a copy left running from example 1
```

Crash it and watch it come back (Ctrl+C to leave the log):

```bash
sudo systemctl kill --signal=KILL heartbeat-agent.service
sudo journalctl -u heartbeat-agent.service -f
```

Remove it:

```bash
sudo systemctl disable --now heartbeat-agent.service
sudo rm /etc/systemd/system/heartbeat-agent.service /etc/sysconfig/heartbeat-agent /usr/local/libexec/heartbeat-agent
sudo systemctl daemon-reload
```

## The dependency demo

`demo-database.service` always fails after two seconds. Three small services depend on it in different ways.

```bash
sudo install -m 0644 demo-*.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl start demo-requires.service            # fails: the database did not start
sudo systemctl start demo-wants.service               # starts anyway, after the database has failed
sudo systemctl start demo-requires-unordered.service  # starts at once, before the failure is known
```

Remove it:

```bash
sudo systemctl stop 'demo-*.service'
sudo rm /etc/systemd/system/demo-{database,requires,requires-unordered,wants}.service
sudo systemctl daemon-reload
sudo systemctl reset-failed demo-database.service
```

`test.sh` runs these situations and checks the results. It runs only in a throwaway machine or container with systemd as PID 1.
