# How this project is built with Claude Code

One short entry per milestone: what was asked for, how it was planned, what the AI got wrong and how that was caught, and what the maintainer decided.

## 2026-12-16: Planning and the move to AlmaLinux

**Asked for:** read the repo, test the tools, and write a plan before any code.

**Planned:** Claude tried the tools on throwaway units before writing the test strategy. That showed that `systemd-analyze verify` exits 0 on a misspelled directive, and that RPMs built on Ubuntu contained the literal text `%systemd_post` instead of a working script.

**What the AI got wrong:**

- The first plan worked around Ubuntu's missing RPM macros with a smoke-test build instead of questioning the platform. The maintainer moved the project to AlmaLinux, which removed the problem.
- It recommended Python for the agent. The maintainer chose Bash, which needs no runtime to be installed.

**The maintainer decided:** AlmaLinux everywhere, a Bash agent, support for EL 8, 9 and 10, container-only testing, and one pull request per chapter.

**A consequence:** Bash cannot listen on a port, so `/healthz` moved to the socket activation chapter.

## 2026-12-16: Workflow, checks and CI

**Asked for:** `CLAUDE.md`, hooks, a chapter skill and this log, plus CI that boots all three releases.

**Built:** one strict unit check, `scripts/verify-units.sh`, shared by the hook, the local checks and CI. It has its own test with deliberately broken units.

**What the AI got wrong:**

- The first version of `verify-units.sh` picked a function by building its name at run time. ShellCheck reported the functions as unreachable, and the code was made explicit.
- The first self-test only checked that bad units were rejected, not why. Run in an incomplete test environment, it reported success because the check itself had crashed. It now requires the expected error message.

**Result:** the first CI run booted all three releases, including EL8's systemd 239, which had been the plan's main risk.

## 2026-12-16: Chapter 1, a minimal service

**Asked for:** the first chapter, with its agent, unit, live test and explanation.

**Planned:** the test was written first. systemd reports success even when SIGTERM simply kills a program, so the test checks that the agent handled the signal itself.

**What the AI got wrong,** found by a separate review agent before the first push:

- The chapter said `Type=exec` needs EL9 or later. Claude had relied on the upstream version number, but Red Hat backported it to EL8. The live test now checks it on every release.
- The chapter implied that the journal keeps logs across reboots. On EL8 and EL9 it normally does not.
- The reason given for the agent's `sleep` and `wait` pattern left out that systemd signals the `sleep` process too. The reviewer showed this by testing both variants.
- Smaller fixes: overstated test coverage in the README, a missing cause of `203/EXEC`, and test cleanup that could have left a failed state behind.

The reviewer found nothing deprecated in the unit.

## 2026-12-16: Chapter 2, restarts, dependencies and settings

**Asked for:** the second chapter. In between, the maintainer added branch protection and a limited GitHub token, so Claude can read CI logs and open pull requests but cannot merge.

**Planned:** directives were checked against each release's source first. That turned up two traps the chapter now teaches: `StartLimitIntervalSec=` is ignored in `[Service]`, and a long `RestartSec=` can stop the default limit from ever triggering.

**What the AI got wrong,** found by a separate review agent before the first push:

- One test could not fail. It claimed to prove that an invalid setting is not retried, but without that feature the start limit leads to the same final state a few seconds later. It now checks that no restart was tried.
- The test for `Requires=` without `After=` did not show that the service was already running before the database failed, which is the point of the example.
- The chapter's start-limit rule left out the time the program runs before each crash.
- Smaller fixes: a journal check that could fail on a slow machine, two inaccurate descriptions of log output, and install steps that left an older copy of the service running.

The reviewer found nothing deprecated.

## 2026-12-16: Chapter 3, timers instead of cron

**Asked for:** the third chapter.

**Planned:** the test never starts the job itself, so every run it counts must come from the timer. Claude expected EL8 to refuse `Restart=` in one-shot services, as upstream 239 does, but checked Red Hat's source first and found that support had been backported. The rule from chapter 1 paid off.

**What the AI got wrong,** found by a separate review agent before the first push:

- A race in the stuck-job test would have made a healthy run fail now and then. The reviewer estimated 2 to 6 percent of runs.
- The chapter advised `Restart=` without a start limit, right after recommending `OnFailure=` alerts. Endless retries would have kept those alerts from ever firing.
- It said that systemd does not start a second copy of a running job, but not that the waiting run starts as soon as the first one ends.
- The check of the shipped schedule accepted an empty value and several wrong schedules.
- Smaller fixes: the removal steps would have broken example 1 or 2, and `list-timers` was described inaccurately.

The reviewer found nothing deprecated.

## 2026-12-16: Chapter 4, socket activation

**Asked for:** the fourth chapter, with the `/healthz` page that Bash cannot serve by itself.

**Planned:** the handler reads from the network, so Claude ran it as an unprivileged temporary user from the start instead of waiting for the hardening chapter.

**What the AI got wrong,** found by a separate review agent before the first push:

- The live test would have failed on EL8 every time. That release keeps the next copy of a socket's service loaded but inactive, and the test counted it as running.
- The chapter said that a flood of connections shuts the socket down. That is true on EL8 and EL9, but EL10 has a second limit that slows connections down first.
- The handler refused HEAD requests, which some monitoring tools send, so a healthy agent could have been reported as down.
- The last test accepted any error as proof that the port was closed. It now requires a refused connection.
- The troubleshooting table left out two causes of an empty answer.

The reviewer found nothing deprecated.

**Also:** a Claude Code safety check blocked one command because it ended with a forced delete. The same facts were gathered without writing any files.

**CI:** all three live tests passed on the first run, but the static job failed because Docker Hub refused the base image download with `too many requests`. Claude compared the images on Docker Hub and Quay: the three test images are identical, and the base image has the same contents with slightly different metadata. The maintainer chose to switch to Quay, which needs no login.

## 2026-12-16: Chapter 5, hardening

**Asked for:** the fifth chapter, with the `systemd-analyze security` score before and after each step.

**Planned:** a score only counts which options are set. Claude therefore added a probe that runs inside the sandbox at every step, where each step has one action that must work before it and fail from then on.

**What the AI got wrong,** found by a separate review agent before the first push:

- The drop-in for EL9 was stored where the unit checker does not look, so a misspelled directive in it passed every check. It has moved, and the score script now rejects unknown directives too.
- The chapter credited step 3 with stopping the service from gaining privileges. `DynamicUser=yes` in step 1 already does most of that.
- There was no warning that `PrivateUsers=yes` breaks services that need a capability, such as a web server on port 80.
- Smaller fixes: a step title that promised too much, two statements that were too absolute, and incomplete advice on writable directories.

The reviewer found nothing deprecated.

**CI:** passed on the first run, and supplied the EL8 and EL10 scores. They held a surprise that is now in the chapter: EL8 gets a better final score than EL9 with less protection, because its systemd does not know the options it lacks.

## 2026-12-16: Chapter 6, logging with journald

**Asked for:** the sixth chapter, with structured fields and `journalctl` recipes.

**Planned:** every recipe is kept in a file that the live test runs, and the test also checks that each one appears in the chapter. The example is a drop-in on top of chapter 5, so it tests logging inside the sandbox as well.

**What the AI got wrong:**

- The unit checker silently skipped drop-ins whose service is in another example. Claude noticed this while planning the chapter, and fixed it with tests first.
- Chapter 1 said that EL8 and EL9 lose logs at reboot. Red Hat's packaging shows that EL10 does too.
- Found by a separate review agent before the first push: the agent's last message could be lost on stop, because systemd also signals the helper that sends it. The reviewer reproduced this in about 1 percent of simulated stops. `KillMode=mixed` fixes it, and the chapter now teaches it.
- The reviewer also corrected the rate limit, which grows with free disk space, and an incomplete warning about line breaks in messages.

The reviewer found nothing deprecated.

**CI:** passed on the first run, but reading the logs showed that one test proved nothing. The containers already had `/var/log/journal`, and journald stores logs on disk whenever that directory exists, so the storage test would have passed without our setting. Neither Claude nor the reviewer had caught this before the push. The test now removes the directory and checks that logs stay in memory before it adds the setting.

## 2026-12-16: Cheaper reviews and shorter sessions

**Asked for:** lower usage. Subagents were 28 percent of it, and all six chapter reviews had run on the most expensive model in use, because nothing told them otherwise.

**Changed:** reviews now have their own agent file with a fixed checklist and a cheaper model, starting with chapter 7. `CLAUDE.md` now tells Claude to suggest `/clear` between chapters, because one long session had cost far more re-reading than all the reviews.

**Not known yet:** whether the cheaper model finds as much. If chapter 7's review looks thin, it goes back.

## 2026-12-16: Chapter 7, RPM packaging

**Asked for:** the seventh and last chapter.

**Planned:** the test upgrades to a made-up next version in which the program, the unit and the default settings have all changed, so it can tell whether a restart picked up each of them. Claude read the macros and triggers in the real EL8 and EL10 packages first, because EL8 restarts services in a different way.

**What the AI got wrong:**

- The first made-up version had a broken unit, because `sed` read `[Service]` as a pattern. Claude saw this when it printed the contents of the built package.
- Claude committed three scripts without their executable bit, and noticed before the push.
- Found by a separate review agent before the first push: the test would have passed without `%systemd_post`. It only checked that the service is disabled after installing, which is the default anyway. It now also installs the package with a preset that enables the service.
- The reviewer also suspected that the packaging job could pass with its only test skipped. A skip there is now a failure.
- Smaller fixes: an ambiguous sentence about `%systemd_postun`, and leftover packages when an output directory is reused.

The reviewer found nothing deprecated.

**CI:** the first run failed on all three releases, and the test was right. The chapter said that a package does not need `systemctl daemon-reload`, because systemd's package takes care of it. Claude had believed the comments in that package, and the reviewer had confirmed the claim from the same source. In reality, EL8 restarted the service with the old unit, and EL9 and EL10 did not forget a removed unit. Claude reproduced both by installing the packages into scratch directories with a stand-in `systemctl` that logs its calls. There, the distribution's own `cronie` package was not followed by a reload on removal either. One line in `%postun` fixes both.

**The cheaper reviewer:** this was its first chapter. It found an important gap in the test, but also confirmed a claim that was wrong. So had Claude, on the more expensive model. Only running the package settled it.
