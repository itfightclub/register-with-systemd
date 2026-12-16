# Plan: register-with-systemd v0.1

Status: **direction agreed 2026-12-16**; dev container moved to AlmaLinux. No example code exists yet.

## Goals

1. A practical guide to running your own apps and agents under systemd on Enterprise Linux 8, 9 and 10. Every example runs, and CI proves it on AlmaLinux.
2. An honest record of building it with Claude Code: how it was planned, built, verified and reviewed.

Out of scope for v0.1: user units, containers managed by systemd (Quadlet), clustering, publishing the RPM to a repository.

## Decisions

| Topic | Decision |
|---|---|
| Example agent | Bash, with no extra runtime |
| Platform | AlmaLinux everywhere: the dev container, the checks and the live tests |
| Releases | AlmaLinux 8, 9 and 10, all in CI |
| Virtual machines | None available, so live tests run in containers and SELinux stays a documented gap |
| Git workflow | One branch and pull request per chapter; nothing is pushed without approval |
| Dev container extras | Man pages and `actionlint` |

## Target versions

| Release | systemd | RPM | Bash | Role |
|---|---|---|---|---|
| AlmaLinux 8 | 239 | 4.14 | 4.4 | Oldest target; sets the baseline |
| AlmaLinux 9 | 252 | 4.16 | 5.1 | Dev container |
| AlmaLinux 10 | 257 | 4.19 | 5.2 | Newest target |

**The base units are written for systemd 239.** Anything newer goes in a separate drop-in file labelled with the release it needs. Of the directives this guide is likely to use, EL8 lacks `ProtectKernelLogs=`, `ProtectClock=`, `ProtectHostname=`, `ProtectProc=`, `ProcSubset=`, `LoadCredential=`, `LogNamespace=` and `FixedRandomDelay=`. `RestartSteps=` exists only on EL10.

The dev container uses AlmaLinux 9 because the `systemd-analyze` in EL8 has no strict or offline mode.

## Repo layout

```text
README.md                  What this is, quick start, chapter list
CLAUDE.md                  Conventions, commands, definition of done, guardrails
.claude/
  settings.json            Hooks and narrow permissions
  hooks/                   The script the hook runs
  skills/add-chapter/      The repeatable "new chapter" workflow
.github/workflows/ci.yml
agent/                     The example agent (one copy, used everywhere)
docs/
  PLAN.md
  AI-WORKFLOW.md
  01-minimal-service.md ... 07-rpm-packaging.md
examples/
  01-minimal-service/      Unit files, README.md (how to run it), test.sh
  ...
  07-rpm-packaging/        Spec file, unit, build.sh, test.sh
scripts/
  check.sh                 All static checks; same command locally and in CI
  verify-units.sh          Used by check.sh and the Claude Code hook
  test-verify-units.sh     Proves verify-units.sh rejects bad units
  run-live.sh              Boots an AlmaLinux init container on the runner
  live-tests.sh            Runs inside that container
```

Each `test.sh` installs its example, asserts behaviour, and cleans up after itself, including on failure. It refuses to run unless systemd is PID 1 and the caller has opted in. CI opts in.

## The example agent

`heartbeat-agent` is a small Bash script. It gains a feature when a chapter needs it:

| Feature | Chapter |
|---|---|
| Logs a heartbeat, exits cleanly on SIGTERM | 1 |
| Reads its settings from environment variables | 2 |
| `--once` mode: do one piece of work and exit | 3 |
| Answers `/healthz` through a systemd socket | 4 |
| Sends structured fields to journald with `logger --journald` | 6 |

**`/healthz` moves from chapter 1 to chapter 4.** Bash cannot listen on a network port by itself. With `Accept=yes`, systemd listens and starts a short-lived script for each connection, so no extra tool is needed. A prototype answered both 200 and 404 requests correctly. Until chapter 4, health means the service is active and its heartbeat is recent.

## Chapters

Every chapter has the same shape: the problem, the unit, how to run it, why each directive is there, how it fails, and links to the man pages.

| # | Chapter | What the test proves |
|---|---|---|
| 1 | Minimal service unit | The service starts, heartbeats reach the journal, and `systemctl stop` exits cleanly |
| 2 | Restart policy, dependencies, environment files | It restarts after `SIGKILL`; the start limit stops a crash loop; a setting in the environment file takes effect; `Requires=` and `Wants=` differ when a dependency fails |
| 3 | Timers instead of cron | The timer itself triggers the service, and the journal shows the run. Starting the service by hand does not count |
| 4 | Socket activation | Nothing is running, a request to the socket starts the handler, and `/healthz` returns 200 |
| 5 | Hardening | The fully hardened service still works, every step lowers the score to an agreed limit, and each step blocks an action that worked before it |
| 6 | Logging with journald | `journalctl` finds entries by custom field, and the documented recipes return results |
| 7 | RPM packaging | Install, upgrade and removal each leave the service in the expected state |

Notes on individual chapters:

- **Chapter 2** separates ordering (`After=`) from requirement (`Wants=`, `Requires=`), because mixing them up is a common mistake.
- **Chapter 4** covers both styles: `Accept=yes`, which the Bash agent uses, and `Accept=no`, where one long-running service takes over the socket. The second is explained but has no Bash example.
- **Chapter 5** records the `systemd-analyze security` score before and after each step. The score measures which sandboxing options are set. It does not prove that a service is secure, and the chapter will say so.
- **Chapter 7** covers `%systemd_post`, `%systemd_preun` and `%systemd_postun`. `%systemd_postun` expands to nothing in upstream 239, 252 and 257. Restarting on upgrade needs `%systemd_postun_with_restart`, which the package uses.

## Testing strategy

### What I found when checking the tools

| Finding | Consequence |
|---|---|
| `systemd-analyze verify` prints a warning for a misspelled directive but **exits 0** | Pass `--recursive-errors=yes` on EL9 and EL10. EL8 has no such option, so there any warning about our units counts as a failure |
| Newer systemd accepts directives that older releases do not have | Verify every unit on all three releases |
| `systemd-analyze security` has no `--offline` mode on EL8 | Score the installed unit in the EL8 live test |
| `verify` fails if the `ExecStart=` program is not installed | Install the agent before verifying, or verify against a staged root |
| On Ubuntu, `rpmbuild` succeeded but wrote the literal text `%systemd_post` into the package | Fixed by moving to AlmaLinux. The RPM test still fails on any unexpanded macro |
| The repo is mounted from Windows: every file appears as mode 0777, and git ignores mode changes | Install units with `install -m 0644`; mark scripts executable with `git add --chmod=+x` |

### Local, in the dev container (AlmaLinux 9)

`scripts/check.sh` runs `shellcheck`, `actionlint`, strict `systemd-analyze verify`, offline security scores with a limit for hardened units, `rpmlint` and a full RPM build.

No unit is started here, because systemd is not PID 1. Until CI has started it, a unit is described as "verified", not "working".

### CI, on GitHub Actions

GitHub does not host AlmaLinux runners. Its Ubuntu machine is used only to start AlmaLinux containers, and every check and test runs inside those.

| Job | Container | Does |
|---|---|---|
| `static` | The dev container image (AlmaLinux 9), built from this repo | `scripts/check.sh` |
| `live` | `quay.io/almalinuxorg/8-init`, `9-init`, `10-init` | Boots systemd, verifies the units with that release, then runs each example's `test.sh`; prints status and journal on failure |
| `rpm` | Built in `almalinux:8`, `9`, `10`; installed in the matching init container | Builds, checks the scriptlets, then tests install, upgrade and removal |

The workflow gets read-only permissions, and third-party actions are pinned to a commit. Hardening scores for all three releases go into the job summary.

### Main risk

systemd 239 from EL8 has not yet been booted in a container on the runner's much newer kernel and systemd. The first CI change will boot all three releases with an empty test, before any chapter depends on it. If EL8 cannot boot there, it will be reported and the EL8 coverage reconsidered, not quietly skipped.

### What these tests will not prove

- **SELinux.** The runner does not enforce it, so a unit could pass CI and still be denied on a real EL host. The guide will say this where it matters.
- **Full hardening.** Containers share the runner's kernel, and some sandboxing can behave differently inside one. A directive that cannot work there is reported as skipped, not passed.
- **Rocky Linux.** It should behave the same, but the guide will call it untested.

## AI workflow (Step 2)

- **Hooks:** after an edit, run `shellcheck` on shell scripts and `verify-units.sh` on unit files.
- **Permissions:** allow the repo's own check commands and read-only git. Pushing and tagging always require explicit approval.
- **Skill:** `add-chapter` creates the example, test and chapter in the standard shape, then runs the checks and a review.
- **Record:** `docs/AI-WORKFLOW.md` gets a short dated entry per milestone, including what the AI got wrong and how it was caught.

## Build order

1. Rebuild the dev container on AlmaLinux 9 and confirm the tools.
2. Step 2 files, the static checks, and a CI workflow that boots all three releases.
3. Chapters 1 to 7 in order, one pull request each. Each needs a working example, a passing CI run, a written chapter and a separate review before the next begins.
4. Final README, then v0.1.
