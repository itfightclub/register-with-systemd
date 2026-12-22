# fake-edr: a stand-in for a vendor's package

This directory plays the part of a third-party agent that you receive from a vendor as a signed RPM. In this repo it is treated as code we did not write and may not change:

- Nothing else in the repo edits, replaces or overrides a file this package installs. Integrations add their own files under `/etc`.
- Nothing in this directory knows about any other package in the repo.
- `rpm -V fake-edr` stays clean, and the package signature stays valid.

The agent does nothing useful. It exists so that registration and systemd ordering can be shown and tested.

## What the package installs

| Path | What |
|---|---|
| `/opt/fake-edr/bin/fake-edr` | The agent: `fake-edr run` |
| `/opt/fake-edr/bin/fake-edrctl`, linked from `/usr/bin/fake-edrctl` | The control tool |
| `/usr/lib/systemd/system/fake-edr.service` | The agent's unit |
| `/etc/fake-edr/fake-edr.conf` | Configuration (`%config(noreplace)`, mode 0600) |
| `/var/lib/fake-edr/` | Registration state (mode 0700) |

The package installs the agent but does **not** enable or start it: it follows the system's presets, which disable third-party units. If someone starts it anyway, it runs and reports itself as unregistered.

## The agent

`fake-edr run` writes one journal entry every `heartbeat_interval` seconds (default 10) with the time and whether the agent is registered, and serves its status:

```console
$ curl -s localhost:47800/status
{"registered":false,"registered_at":null,"agent_id":null,"machine_match":null,"time":"...","systemd":{"booted":true,"managed":true,"unit":"fake-edr.service","invocation_id":"...","error":null}}
```

- `machine_match` compares the machine the agent registered on with the current one (`/etc/machine-id`); `false` suggests a cloned image.
- `systemd` reports whether systemd is PID 1 and whether a systemd unit started the agent. The agent only reports this; it never acts on it.

Journal fields: `FAKE_EDR_EVENT` (`started`, `heartbeat`, `stopped`, `registration_cleared`), `FAKE_EDR_REGISTERED`, `FAKE_EDR_AGENT_ID`, `FAKE_EDR_MACHINE_MATCH`, `FAKE_EDR_SYSTEMD_BOOTED`, `FAKE_EDR_SYSTEMD_MANAGED`.

```console
$ journalctl -u fake-edr FAKE_EDR_EVENT=heartbeat -o verbose
```

## The control tool

Registering and starting are separate steps.

| Command | Exit codes |
|---|---|
| `fake-edrctl management token set TOKEN [--force]` | 0 registered or already registered, 3 token rejected, 75 try again later, 77 not root, 78 configuration problem |
| `fake-edrctl management token clear` | 0 |
| `fake-edrctl management status [--json]` | 0 registered, 1 not registered |
| `fake-edrctl control start\|stop\|status` | `systemctl`'s exit code; 69 without systemd |
| `fake-edrctl config show` | 0; the demo token is redacted |
| `fake-edrctl version` | 0 |

Usage errors exit 2. The token is checked against `demo_token` in the configuration, because this demo has no management server. The token is never printed or logged, but like any command-line argument it is visible in `ps` while the command runs.

`management token set` writes nothing to the journal, on purpose: journald stores the sending process's command line (`_CMDLINE`), which would include the token. Whoever runs the command reports the result from its exit code and output.
