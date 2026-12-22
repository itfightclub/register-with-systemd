# fake-edr-register

Registers the fake-edr agent once per machine, before the agent starts, without changing the agent's package.

## What it installs

| Path | What |
|---|---|
| `/usr/libexec/fake-edr-register/fake-edr-register` | The registration script |
| `/usr/lib/systemd/system/fake-edr-register.service` | A oneshot service that runs it |
| `/etc/systemd/system/fake-edr.service.d/10-fake-edr-register.conf` | A drop-in for the vendor's unit: `Requires=` and `After=fake-edr-register.service` |
| `/etc/fake-edr-register/token` | The demo token (`%config(noreplace)`, root:root 0600) |
| `/var/lib/fake-edr-register/registered` | The marker, written after a successful registration |

Nothing the `fake-edr` package owns is changed: `rpm -V fake-edr` stays clean.

## What happens when

| When | What happens |
|---|---|
| First install, systemd running | Both units are enabled and the registration runs now. The agent is not started or restarted: it starts at the next boot, or when you start it. If it is already running, it reports `registered:true` at its next heartbeat |
| First install in an image build (systemd not running) | Both units are enabled; nothing runs. Registration happens at first boot |
| Every boot | The registration service runs before the agent. With a marker from this machine it does nothing |
| Upgrade | Units are reloaded. Nothing is restarted and the agent is not registered again |
| Removal | The registration service is disabled and its files, the drop-in and the marker are removed. **The agent keeps running and stays registered.** A token file you edited stays behind as `token.rpmsave` |

## A bad token

The registration fails without retrying, and because of `Requires=`, systemd does not start the agent: `systemctl --failed` shows the registration service, and `systemctl start fake-edr` fails with a dependency error. This fails closed and visibly, instead of running an agent that reports to no one. To recover, fix the token and run `systemctl start fake-edr`.

A side effect of `Requires=`: restarting `fake-edr-register.service` by hand also restarts the agent.

## Registering again

`/usr/libexec/fake-edr-register/fake-edr-register --force` replaces the registration with a new agent ID. The script also does this by itself when the marker was written on another machine, which happens when an image was captured after registration and `/etc/machine-id` was reset.

## The token

For this demo the token is a plain file. **A token baked into an RPM can be read by anyone who can download the package.** In production, fetch it at first boot from a secrets manager; the script shows where, in commented-out lines.
