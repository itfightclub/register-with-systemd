# Golden images with fake-edr-register

How to put the agent and fake-edr-register into an image that is cloned to many machines, so that each clone registers once, as itself, at its first boot.

Scenarios 11 and 11b in `docs/PLAN.md` test this on AlmaLinux 8, 9 and 10: a `podman build` image, two clones of it, a badly cleaned clone (`scripts/run-golden-image.sh`), and `dnf --installroot` on a running system (the `installroot` suite in `tests/live/`). Not tested: `docker build`, a plain chroot, the journal cleanup, and the `token clear` recovery below.

## What happens when

| When | What fake-edr-register does |
|---|---|
| Image build (no running systemd) | Enables `fake-edr-register.service` and `fake-edr.service`. Registers nothing: no marker, no `registration.json`, no agent ID |
| First boot of a clone | `fake-edr.service` requires the oneshot, so the oneshot runs first and registers this machine. Then the agent starts, registered |
| Every later boot | The marker matches the machine ID: "already registered", nothing else |

`%post` tells an image build from a running system by looking for `/run/systemd/system`. It is missing in:
- a `podman build` or `docker build` step,
- a chroot that does not bind-mount the host's `/run`,
- `dnf --installroot DIR`, even on a host where systemd runs. rpm runs the scriptlets chrooted into `DIR`, where `/run` is empty, so `%post` only enables the units in `DIR` and leaves the host alone. The `installroot` live suite checks both sides. Installing systemd into `DIR` writes a machine ID there, though: empty it before you capture the root (see below).

Do not install the packages on a running machine and then capture it as the image. That machine registers at once, and the image carries its registration (see "Clones" below).

## Building the image

Install from your signed repository, as on any machine. A container image, for example:

```dockerfile
FROM quay.io/almalinuxorg/9-init
COPY register-with-systemd.repo /etc/yum.repos.d/
RUN dnf -y install fake-edr-register && dnf clean all
RUN truncate -s 0 /etc/machine-id
```

`tests/golden-image/Containerfile` is the version the tests build.

## Before you capture the image

Checks, all on the image:

- [ ] No marker: `/var/lib/fake-edr-register/registered` does not exist.
- [ ] No agent state: `/var/lib/fake-edr/registration.json` does not exist, and `fake-edrctl management status` prints `not registered` and exits 1. If the agent was registered by mistake, run `fake-edrctl management token clear` and delete the marker.
- [ ] Both units are enabled: `systemctl is-enabled fake-edr-register.service fake-edr.service` prints `enabled` twice. This works without a running systemd.
- [ ] `/etc/machine-id` is empty (`truncate -s 0 /etc/machine-id`), not deleted. Each clone then gets its own machine ID at first boot, and the marker can tell clones apart.
- [ ] The journal is empty, if the image was ever booted: `rm -rf /var/log/journal/*`. Otherwise each clone starts with the build machine's log.
- [ ] `rpm -V fake-edr` prints nothing: the vendor's files are unchanged.

`tests/golden-image/check-image.sh` makes all of these checks except the journal one.

## The token

The demo token is a plain file, `/etc/fake-edr-register/token`, so every clone gets the same one from the image. In production, don't bake a real token into the image or the RPM. Fetch it at first boot from a secrets manager instead: the registration script has the commented-out lines for that, directly above the line that reads the file. The image then holds no secret, and a token can be rotated without rebuilding the image.

## Clones

The marker records the machine ID it was written on. What a clone does depends on how well its image was cleaned:

| How the image was made | machine-id on the clone | Marker on the clone | What happens |
|---|---|---|---|
| Cleaned as above | new | none | Normal first-boot registration |
| machine-id cleared, registration left behind | new | stale | **Detected**: a `clone_detected` warning in the journal, then a forced registration with a new agent ID |
| Nothing cleaned | same as the source | same as the source | **Not detectable on the machine.** Every clone reports the source machine's agent ID. Only the vendor's server could notice |

Find detected clones in the journal:

```sh
journalctl SYSLOG_IDENTIFIER=fake-edr-register FAKE_EDR_REGISTER_EVENT=clone_detected
```

The test makes the middle case on purpose. It registers a container, stops it, commits it as an image, and empties only its machine ID. Then it checks that a container booted from that image detects the stale marker and gets a new agent ID.
