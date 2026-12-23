# Plan: register-with-systemd

Status: **approved**; milestones 1–5 are done (last revised 2026-12-23). Progress is in the milestone table below.

## Goal

This repo shows the real-world pattern for registering a third-party agent, such as an EDR or security agent. The vendor ships the agent as a signed RPM with its own systemd unit, and we may not edit any of it. Two RPMs are built:

| RPM | Role | Source |
|---|---|---|
| `fake-edr` | Pretend vendor package. We treat it as code we *received*: signed, never edited by us. | `fake-edr/` |
| `fake-edr-register` | The deliverable. It `Requires: fake-edr`, registers the agent at first boot, and enables the agent. | `fake-edr-register/` |

Supported releases: AlmaLinux 8, 9 and 10. The floor is EL8: systemd 239, Bash 4.4 and rpm 4.14.

**The boundary.** fake-edr is the vendor's file. Everything that links registration to the agent belongs to fake-edr-register: the `Requires=`/`After=` drop-in, the oneshot, the script, the token, the marker, enabling the agent and every override. fake-edr knows nothing about fake-edr-register. It has no hooks, no options added for our sake and no files in `/etc/systemd/system`. What fake-edr does on its own (its unit, its `%post`, its config, its `fake-edrctl` tool) is ordinary behaviour for a typical vendor agent and would exist without us. `scripts/check.sh` enforces this: no file under `fake-edr/` may mention `fake-edr-register`.

The repo describes fake-edr only as "a typical vendor agent" and never compares it to a real product.

## Layout

```
.gitattributes .gitignore LICENSE README.md CLAUDE.md
.devcontainer/                 Dockerfile, devcontainer.json (exist already)
.claude/
  settings.json                narrow permissions + PostToolUse hook
  hooks/check-edited-file.sh   gofmt/go vet, shellcheck, strict unit check, actionlint
  agents/reviewer.md           general reviewer (from the archive's chapter reviewer)
  skills/finish-milestone/     the one reusable skill: the definition of done, step by step
.github/workflows/ci.yml
fake-edr/                      "vendor" source tree, its own Go module, standard library only
  go.mod                       module example.com/fake-edr
  cmd/fake-edr/                the daemon: fake-edr run
  cmd/fake-edrctl/             the admin tool
  internal/{config,state,journal,status}/   (+ *_test.go)
  packaging/
    fake-edr.spec
    fake-edr.service           the vendor's unit; we never touch it
    fake-edr.conf              /etc/fake-edr/fake-edr.conf
  VENDOR.md                    "this directory stands in for a vendor's signed package"
fake-edr-register/
  fake-edr-register            Bash 4.4 script -> /usr/libexec/fake-edr-register/
  fake-edr-register.service    Type=oneshot, RemainAfterExit=yes
  fake-edr.service.d/10-fake-edr-register.conf   Requires= + After=
  token                        /etc/fake-edr-register/token, obviously fake
  fake-edr-register.spec  fake-edr-register.rpmlintrc  README.md
scripts/
  build-rpms.sh                vendor|register|all: go build (CGO_ENABLED=0) + rpmbuild
  sign-and-publish.sh          throwaway GPG key, rpmsign, createrepo_c, signed repomd.xml
  check.sh                     every static check (local and CI)
  check-no-secrets.sh          GitHub tokens + PGP private key blocks
  verify-units.sh              strict unit check (adapted from archive)
  test-verify-units.sh         its self-test (adapted from archive)
  test-fake-edr-register.sh    the registration script's logic, with a stub fake-edrctl
  build-test-repo.sh           build, sign and publish the test repositories (for both runners)
  run-live.sh live-lib.sh live-tests.sh   run each suite in tests/live/ in a fresh container
  run-golden-image.sh runner-lib.sh       scenario 11: build a golden image, boot clones of it
tests/live/SUITE/              one script per scenario, run inside the container: vendor,
                               register-stopped, register-running, bad-token, no-systemd, installroot
tests/golden-image/            Containerfile, check-image.sh, check-first-boot.sh
tests/fixtures/register-with-systemd.repo   test-only dnf repo file, repo id [register-with-systemd] (not shipped)
docs/
  PLAN.md  AI-WORKFLOW.md  GOLDEN-IMAGE.md
```

## Design

### fake-edr (the vendor package)

**Install behaviour.**
- The package installs the agent but neither enables nor starts it. `%post` runs `%systemd_post`, which follows AlmaLinux's presets, and those disable third-party units.
- If someone starts it anyway, it runs and reports itself as unregistered.

**Binaries.** One static Go build (`CGO_ENABLED=0`, `-trimpath`, `GOAMD64=v1`, `GOTOOLCHAIN=local`) produces both programs:
- `/opt/fake-edr/bin/fake-edr`, the daemon
- `/opt/fake-edr/bin/fake-edrctl`, linked from `/usr/bin/fake-edrctl`

**`fake-edr run`** (started by the unit):
- Every `heartbeat_interval` seconds (default **10**) it writes one journald entry with `MESSAGE`, `FAKE_EDR_REGISTERED=true|false`, `FAKE_EDR_AGENT_ID`, `FAKE_EDR_MACHINE_MATCH` and `PRIORITY`. Entries use the native journal protocol over `/run/systemd/journal/socket` and fall back to stderr outside systemd.
- `GET /status` on `127.0.0.1:47800` (`status_listen`) returns `{"registered","registered_at","agent_id","machine_match","time","systemd":{...}}`, with `null`s while the agent is unregistered.
- State is re-read on every tick and request, so a registration made while the agent runs shows up at the next tick without a restart.
- **systemd status.** The agent reports how it is being run. It takes no action based on this; it only reports.

  ```json
  "systemd": {
    "booted": true,                 // /run/systemd/system exists (systemd is PID 1)
    "managed": true,                // INVOCATION_ID is set: started by a systemd unit
    "unit": "fake-edr.service",     // from /proc/self/cgroup, null if unknown
    "invocation_id": "3f2a...",     // null when not managed
    "error": null                   // "not running on a systemd system" or
                                    // "not started by systemd" otherwise
  }
  ```

  The same facts go into each journal entry as `FAKE_EDR_SYSTEMD_BOOTED` and `FAKE_EDR_SYSTEMD_MANAGED`. They are written to stderr when there is no journal.

**`fake-edrctl`**, the admin tool, which works the way a typical vendor's control CLI does:

| Command | What it does | Exit codes |
|---|---|---|
| `management token set <token> [--force]` | Compares the token with `demo_token` in the config. On a match it writes `/var/lib/fake-edr/registration.json` atomically with a random `agent_id`, `registered_at` and the `machine_id`. Already registered: no change, exit 0, unless `--force` is given | 0 ok or already registered, 2 usage, 3 token rejected, 75 temporary (lock held, state dir missing), 77 not root, 78 configuration missing or invalid |
| `management token clear` | Removes the registration. The golden-image docs use it | 0 |
| `management status [--json]` | Registered?, `agent_id`, `registered_at`, `machine_match` | 0 registered, 1 not registered |
| `control start\|stop\|status` | Wraps `systemctl start/stop/is-active fake-edr`. Without systemd as PID 1 it prints "not a systemd system" and exits 69 | systemctl's codes, 69 |
| `config show` | Prints the effective config with `demo_token` redacted | 0 |
| `version` | Version and build info | 0 |

The token is passed on the command line and may show up in `ps`, which is accepted for a fake token. No program ever *logs* it, and scenario 10 checks that.

**Config** `/etc/fake-edr/fake-edr.conf`:
- INI style, `%config(noreplace)`, read by a small parser from the standard library.
- Holds the fields a typical vendor agent has. Only the ones marked "used" change behaviour; the rest are parsed, validated and shown by `config show` so the file looks real.

```ini
[agent]
heartbeat_interval = 10          ; used
status_listen = 127.0.0.1:47800  ; used
log_level = info                 ; used (debug adds detail to the journal)

[management]
server_url = https://management.fake-edr.invalid   ; shown only; .invalid never resolves
site_id =
group =
tags =
demo_token = ZmFrZS1yZWdpc3RyYXRpb24tYWJjMTIz      ; used: base64 of "fake-registration-abc123"

[proxy]
url =
no_proxy =

[update]
channel = stable
auto_update = false

[protection]
tamper_protection = false
```

**Unit.**
- `Type=exec` (Red Hat backported it to EL8) with `ExecStart=/opt/fake-edr/bin/fake-edr run` and `Restart=on-failure`.
- `After=network-online.target`, `Wants=network-online.target`, `[Install] WantedBy=multi-user.target`.
- It runs as root, as real EDR agents do.

**Spec.**
- `%dir /var/lib/fake-edr` is owned by the package.
- **Built once on EL9, installed on EL8 to 10**, so the scriptlets use plain `systemctl` instead of the `%systemd_*` macros: on EL9 those expand to `systemd-update-helper`, which EL8's systemd 239 lacks (found in the milestone 3 review).

### fake-edr-register (the deliverable)

**`%post`.** On **first install only** (`$1 -eq 1`), the first thing it does is check what kind of system it is on:

| Situation | How it is detected | What `%post` does |
|---|---|---|
| systemd running | `/run/systemd/system` exists | `daemon-reload`; enable `fake-edr-register.service` and `fake-edr.service` if they are not enabled yet; **start `fake-edr-register.service` only**, which runs the register command now. The agent is not started or restarted. It starts at the next boot or when an admin starts it. If it is already running, it reports `registered:true` at its next tick |
| systemd installed but not running: image build, chroot | `systemctl` exists, no `/run/systemd/system` | Enable both (works offline). Print "systemd is not running: registration will happen at first boot". Never registers, so golden images stay clean |
| no systemd at all | no `systemctl` | Nothing: no enabling, no registering, no starting. One line says systemd was not found. Kept for `rpm --nodeps`; dnf cannot get here, because fake-edr requires systemd |

Starting the oneshot does not start the agent, because the `Requires=` points from the agent to the oneshot, not the other way round.

- **Upgrades** never re-enable anything, so an admin's `systemctl disable` sticks.
- `%systemd_post` still runs for the standard preset handling.

**The script** `/usr/libexec/fake-edr-register/fake-edr-register` (Bash 4.4):
1. If the marker `/var/lib/fake-edr-register/registered` exists and its `machine_id` matches `/etc/machine-id`, log "already registered" and exit 0.
2. If the marker exists but the `machine_id` differs, this is a clone: log a warning and use `--force`. See "Cloned images" below.
3. Read the token. Directly above the plain-file line sit the commented-out `vault` and `aws secretsmanager` lines. The file must be `root:root 0600`.
4. Run `fake-edrctl management token set "$TOKEN"`, retrying with backoff of 2, 4, 8, 16, 30 and 30 s. Codes 2, 3, 77 and 78 are not retried.
5. Write the marker atomically.
- It logs through `logger --journald` with `FAKE_EDR_REGISTER_*` fields, and never uses `set -x`.
- `fake-edr-register --force` forces a fresh registration.

**`fake-edr-register.service`.**
- `Type=oneshot`, `RemainAfterExit=yes`.
- `After=network-online.target`, `Wants=network-online.target`, `Before=fake-edr.service`.
- `TimeoutStartSec=5min`, `[Install] WantedBy=multi-user.target`.
- Sandboxed: `NoNewPrivileges`, `PrivateTmp`, `ProtectHome`, `ProtectSystem=strict` with `ReadWritePaths=` only for `/var/lib/fake-edr` and `/var/lib/fake-edr-register`.

**Drop-in** `/etc/systemd/system/fake-edr.service.d/10-fake-edr-register.conf`: `Requires=fake-edr-register.service` and `After=fake-edr-register.service`.

**Spec.**
- `Requires: fake-edr`, `BuildArch: noarch`.
- `%postun` runs `daemon-reload`, then `%systemd_postun` **without restart**. Restarting the oneshot would restart the agent through `Requires=`.
- `%config(noreplace) %attr(0600,root,root) /etc/fake-edr-register/token`.

### Bad token: the agent does not start

The oneshot fails, so `Requires=` + `After=` fail `fake-edr.service` with result `dependency`.

**Why.** It fails closed and loudly: the failure shows in `systemctl --failed` and the system state becomes degraded. It also follows from the drop-in alone, with no extra logic.

Recovery: fix the token, then `systemctl start fake-edr`. Side effect: a manual restart of `fake-edr-register.service` also restarts the agent.

### Removal: the agent keeps running (decided)

- On erase, `%preun` only *disables* the oneshot. `%systemd_preun fake-edr-register.service` sits directly below it, commented out, with the note "use this instead if removing fake-edr-register should also stop the agent".
- With `Requires=`, stopping the oneshot would stop the agent; CI will confirm that.
- We remove our files, the drop-in and the marker, then `daemon-reload`.
- The vendor registration stays.
- An edited token file stays behind as `token.rpmsave`, and the README says so.
- We leave `fake-edr.service` enabled. Removing the helper shouldn't switch off a security agent.

### Golden image

- **`dnf --installroot` on a host where systemd runs** (raised by the milestone 4 review): the worry was that `%post` would find the host's `/run/systemd/system` and act on the host. rpm runs scriptlets chrooted into the install root, where `/run` is empty, so `%post` should take the image-build branch. Scenario 11b tests it instead of changing `%post` on a theory.

- **Build time.** Installing during an image build only enables units, so there is no marker, no `registration.json` and no `agent_id`.
- **First boot.** `fake-edr.service` pulls in the oneshot, which registers first.
- **`docs/GOLDEN-IMAGE.md`** lists the checks and cleanup:
  - no marker
  - `fake-edrctl management status` reports unregistered (or run `management token clear`)
  - `truncate -s0 /etc/machine-id`
  - clear the journal
  - the real token comes from a secrets manager at first boot, not from the image

### Cloned images: what can and cannot be detected

| How the image was made | machine-id on the clone | marker on the clone | What happens |
|---|---|---|---|
| Cleaned properly | new | none | Normal first-boot registration |
| machine-id cleared, registered state left behind | new | stale | **Detected**: warning, then `--force`, which gives a new `agent_id` |
| Nothing cleaned | same | same | **Not detectable locally**. Only a vendor server could notice. Documented as a limit |

## Test plan

**Static checks** (`scripts/check.sh`, dev container and CI):
- shellcheck, actionlint, gofmt -l, go vet, golangci-lint, go test.
- The strict unit check + its self-test.
- rpmlint.
- check-no-secrets.
- The boundary check.

**Build** (throwaway containers on the runner):
- fake-edr once, in `almalinux:9`: Go build, then rpmbuild, releases 1 and 2.
- fake-edr-register in `almalinux:N`, the release under test, so its systemd macros match; releases 1 and 2.
- Signing and the repositories in `almalinux:9`.
- Throwaway RSA-4096 key in a temporary `GNUPGHOME`, then `rpmsign`.
- `createrepo_c`, with `repomd.xml` signed too.
- xz payload, so EL8's rpm 4.14 can read it.
- Only the public key leaves the build container.

**Live tests**, in `quay.io/almalinuxorg/{8,9,10}-init`, privileged, runner only:
- Each suite (a folder of `tests/live/`) gets a fresh container: boot, its `NN-*.sh`, reboot, its `NN-*.after-reboot.sh`. Suites need different starting points (agent stopped or running, a wrong token, no systemd), and a fresh container keeps them from depending on each other.
- The `no-systemd` suite runs in plain `almalinux:N` (`sleep infinity`), with no reboot.
- The repo is mounted read-only.
- `tests/fixtures/register-with-systemd.repo` defines repo id `register-with-systemd` with `gpgcheck=1` and `repo_gpgcheck=1`.
- Everything is installed with `dnf install`.

| # | Scenario | Pass means |
|---|---|---|
| 0 | Signature check is real | Repositories with an unsigned and a tampered fake-edr RPM are each **refused**; the good repository installs |
| 0b | Dependencies | `dnf install fake-edr-register` alone pulls in fake-edr, and `rpm -q --whatrequires fake-edr` lists fake-edr-register |
| 1 | fake-edr alone | After install and after a reboot: **not enabled, not active**. `systemctl start fake-edr` → `/status` `registered:false`, `systemd.booted:true`, `systemd.managed:true`, `unit:"fake-edr.service"`; journal has `FAKE_EDR_REGISTERED=false` from that PID. `fake-edr run` started by hand → `managed:false` with its error |
| 2a | Install fake-edr-register, agent stopped | Both units enabled; registration done at once (marker, `registration.json`); agent **still inactive**. After reboot: agent active, `registered:true` |
| 2b | Install fake-edr-register, agent running | Agent keeps its main PID (not restarted); `/status` flips to `registered:true` within one tick; journal shows false, then true from the same PID |
| 3 | Reboot | After `podman restart`: registered; the oneshot finished before the agent started |
| 4 | Bad token | A wrong token in place before install (rpm writes `token.rpmnew`): oneshot failed with exit 3, **no retries**, no marker; `systemctl start fake-edr` fails on the dependency; `/status` unreachable; fixing the token + start recovers, and the registration holds after a reboot |
| 5 | Retry/backoff | Lock held for 5 s: retries with growing delays, then success |
| 6 | Re-run | The script run again, and every later boot: only "already registered" in the journal; `agent_id` unchanged; agent PID unchanged. (Not a restart of the oneshot: through `Requires=`, that restarts the agent too) |
| 7 | Upgrades | Both packages `-1` → `-2`: same `agent_id`, no new registration; an admin-disabled agent stays disabled |
| 8 | Vendor package untouched | `rpm -V fake-edr` empty; `rpm -K` valid with our key id; drop-in owned by fake-edr-register |
| 9 | Removal | Agent still active with the same PID and still registered; our unit, drop-in and marker gone; `DropInPaths` empty |
| 10 | Token never logged | The token appears in no journal entry (`journalctl -o export`), no file under `/var/log` or `/run/log`, and not in `/status` (it may appear in `ps`) |
| 11 | Golden image | `podman build` from `N-init` installing from the repo: no marker, no `registration.json`, empty machine-id; two containers from it get **different** `agent_id`s at first boot. A second image with stale state and a cleared machine-id is detected and re-registered |
| 11b | `dnf --installroot` | In a booted `N-init` container, installing into an empty root enables both units in that root and registers nothing there; on the host nothing is installed, enabled, started or registered, before and after a reboot |
| 12 | Force | `fake-edr-register --force` gives a new `agent_id` and updates the marker |
| 14 | Vendor upgrade and removal | The vendor package's own scriptlets on each release: upgrading a running, enabled agent keeps it enabled and restarts it with the new version (new PID, journal shows release 2); removal stops and disables it and systemd forgets the unit. Runs last |
| 13 | No systemd | In a plain `almalinux:N` container (not `-init`): installing fake-edr-register enables both units (symlinks in `multi-user.target.wants`), prints "registration will happen at first boot", and registers and starts nothing (no marker, no `registration.json`); `fake-edr run` started by hand serves `/status` with `systemd.booted:false` and `error:"not running on a systemd system"`; `fake-edrctl control start` exits 69 |

Each scenario must fail if the feature is broken. Skips are reported as skipped. SELinux is not tested.

**CI jobs.** Each job builds its own RPMs, so no artifact action and no shared key:
- `Static checks (AlmaLinux 9)`
- `Live tests (AlmaLinux 8|9|10)`
- `Golden image (AlmaLinux 8|9|10)`

The `protect-main` ruleset exists with no required checks. Each check is added after its first run.

## Milestones (one branch and PR each; I ask before every push)

| # | Milestone | What it delivers | Status |
|---|---|---|---|
| 1 | **Repo hygiene** | LF line endings (`.gitattributes`), `.gitignore`, the cleaned-up dev container, this plan, `CLAUDE.md` | Done (PR #1) |
| 2 | **AI workflow and checks** | `CLAUDE.md` commands, `.claude/settings.json` with the edit hook (gofmt/go vet, shellcheck, strict unit check, actionlint, rpmlint), the reviewer agent, the `finish-milestone` skill, the first `docs/AI-WORKFLOW.md` entries, `verify-units.sh` + self-test, `check-no-secrets.sh` + self-test, `check.sh`, the CI job `Static checks (AlmaLinux 9)` | Done (PR #2) |
| 3 | **fake-edr** (vendor package) | The Go daemon and `fake-edrctl`, its unit and config, the signed RPM, the local signed dnf repo, live tests on AlmaLinux 8, 9 and 10: scenarios 0, 1, 8 and 14 | Done (PR #3) |
| 4 | **fake-edr-register** (the deliverable) | The registration script, oneshot service, drop-in and RPM, the script's own tests, live-test suites; scenarios 0b, 2a–7, 9, 10, 12 and 13 | Done (PR #4) |
| 5 | **Golden image** | Scenarios 11 and 11b + `docs/GOLDEN-IMAGE.md`, the CI job `Golden image (AlmaLinux 8\|9\|10)` | Done (PR #5) |
| 6 | **README and final review** | The full README (vendor-package explanation, warning about tokens baked into RPMs) and a whole-repo review | |

A milestone is done when `scripts/check.sh` passes, CI is green on 8, 9 and 10 (from milestone 3 on), a separate reviewer pass has run, and `docs/AI-WORKFLOW.md` has an honest dated entry. The status column is updated in each milestone's PR.

## What I reused from the archive, and why

From `itfightclub/register-with-systemd-archive` at commit `41ccec3`, cloned outside `/workspace`; nothing copied yet.

| Item | Taking | Adapting | Why |
|---|---|---|---|
| `.gitattributes` | as is (`* text=auto eol=lf`) | none | Every file here is CRLF today; units and scripts break with CRLF |
| `scripts/verify-units.sh` | `--recursive-errors --root` on EL9+, host mode on EL8, 0644 staging, `-elN.conf` skip | the drop-in's parent unit lives in `fake-edr/packaging/`; programs come from the build output | A plain `systemd-analyze verify` exits 0 on typos |
| `scripts/test-verify-units.sh` | the cases and "fail for the right reason" | add a cross-directory drop-in case | It caught a crashing check that looked like success |
| `run-live.sh`, `live-lib.sh`, `ci.yml` | boot `N-init` with podman `--privileged --systemd=always`, wait for `running`/`degraded`, dump failed units and journal on failure; Quay; SHA-pinned checkout without stored credentials; `contents: read` | scenarios in `tests/live/`, build/sign/repo step, golden-image mode | Proven on all three releases |
| `live-tests.sh`, `check.sh`, `check-no-tokens.sh` | not on the original list, but needed by the above | small rewrites | |
| `.claude/hooks/check-edited-file.sh` | dispatch by file type, exit 2 | `jq` instead of `python3`; `gofmt -l` + `go vet` | |
| `.claude/agents/chapter-reviewer.md` | the checklist | general `reviewer.md`, plus RPM scriptlets and signatures | |
| Lessons in `CLAUDE.md` / `AI-WORKFLOW.md` | EL8 limits; check Red Hat backports; `install -m 0644`; `git add --chmod=+x`; strict verify; `daemon-reload` in `%post`/`%postun`; "works" only after running; only running a package settles a claim; containers already have `/var/log/journal` | into the new `CLAUDE.md` | |

**Not taken:** chapters, examples, the Bash heartbeat agent, the `add-chapter` skill, towncrier.

## Decisions (2026-12-22)

- **Vendor install:** installed, not enabled, not started. If started, it runs and reports unregistered.
- **Vendor CLI:** `fake-edrctl` with `management` / `control` / `config` subcommands.
- **Names:** the repo and the dnf repo id are `register-with-systemd`. The fake agent is `fake-edr`. The registration package and its service are `fake-edr-register`.
- **Deliverable install:** on first install with systemd running, it enables both units and runs only the register command (the oneshot); it never starts the agent. Image builds: enable only. No systemd: nothing.
- **systemd status:** the agent reports on `/status` and in the journal whether systemd is PID 1 and whether a unit started it. It never acts on that.
- **Register vs start:** `fake-edrctl management token set` only registers. Starting is always a separate step (`control start` or systemctl), which is the common split in vendor CLIs.
- **Config:** port 47800 and a 10 s heartbeat, plus the usual vendor fields (mostly display-only).
- **Removal:** the agent keeps running; the stopping variant is commented out.
- **Clones:** `--force`; the script re-registers when the machine-id does not match.
- **Token:** plain text, may appear in `ps`, never logged.
- **Signed install:** local `createrepo_c` repo, `gpgcheck=1`, `repo_gpgcheck=1`.
- **Boundary:** all linking lives in fake-edr-register.
- **Builds (decided after milestone 3):** fake-edr is built once, on EL9, and installed on all three releases, as a vendor ships it. fake-edr-register is built on each release, in that release's own container, with a dist tag, so its `%systemd_*` macros match the systemd it installs on. CI jobs stay parallel: public-repo runners are free, and gating would only delay results.
- **Names:** no real agent product is named or compared to, anywhere in the repo.

## Open questions

None at the moment.

## To discuss later

- **systemd as PID 1 in the dev container**: privileged container, cgroup v2 under WSL2, an init image as the base, and the effect on VS Code attaching.
- **Vendor upgrades with our `Requires=`**: confirm in CI how `%systemd_postun_with_restart` behaves, then document it.
- **A local check for product names**: a pattern file kept outside the repo, used by a hook. The names must not appear in the repo, not even in a check.
