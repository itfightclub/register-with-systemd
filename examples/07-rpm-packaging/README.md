# Example 7: an RPM package

Explained in [chapter 7](../../docs/07-rpm-packaging.md). Run these commands from this directory on AlmaLinux 8, 9 or 10.

If you installed the agent by hand in an earlier example, remove it first. Files in `/etc/systemd/system` take priority, so systemd would keep using them instead of the packaged ones:

```bash
sudo systemctl disable --now heartbeat-agent.service
sudo rm -rf /etc/systemd/system/heartbeat-agent.service /etc/systemd/system/heartbeat-agent.service.d
sudo rm -f /usr/local/libexec/heartbeat-agent /etc/sysconfig/heartbeat-agent
sudo systemctl daemon-reload
```

Build the package, as an ordinary user, on the release that will run it:

```bash
sudo dnf install rpm-build systemd-rpm-macros
./build.sh ~/heartbeat-rpm
```

Install and start it:

```bash
sudo dnf install ~/heartbeat-rpm/heartbeat-agent-0.1.0-1.*.noarch.rpm
sudo systemctl enable --now heartbeat-agent.service
systemctl status heartbeat-agent.service
```

To try an upgrade, change something in `../../agent/heartbeat-agent`, raise `Version:` in `heartbeat-agent.spec`, and then build and install again. The service restarts by itself.

Remove it:

```bash
sudo dnf remove heartbeat-agent
```

If you changed `/etc/sysconfig/heartbeat-agent`, your version stays behind as `heartbeat-agent.rpmsave`.

`test.sh` checks install, upgrade and removal with the two packages that `build-test-packages.sh` makes. It runs only in a throwaway machine or container with systemd as PID 1.
