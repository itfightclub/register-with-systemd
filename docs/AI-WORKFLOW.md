# How this project is built with Claude Code

One short entry per milestone: what was asked for, how it was planned, what the AI got wrong and how that was caught, and what the maintainer decided. Entries are dated and honest: a mistake caught late is still recorded.

## 2026-12-22: A restart

This repo starts over. An earlier attempt, kept as a private archive, set out to write a general guide to running your own programs under systemd. That was the wrong goal: the earlier brief described the wrong project. It was not an AI mistake. The real goal is narrower and more practical: registering a third-party agent that ships as a vendor-signed RPM with its own systemd unit, without touching the vendor's package.

The archive still held useful, tested pieces. A few were brought over and adapted, and each is listed with the reason in `docs/PLAN.md` under "What I reused from the archive". Its chapters and example agent were not.

## 2026-12-22: Planning, and milestone 1

**Asked for:** read the new repo and the archive, write `docs/PLAN.md`, and stop for approval. Then repo hygiene and `CLAUDE.md`.

**Planned:** Claude read the archive's scripts, CI, hook, reviewer and lessons, plus the dev container, before writing the plan. Reading the brief against how systemd and dnf really behave turned up four problems that changed the design before any code existed:

- The brief's `%systemd_preun` would stop the registration service on removal, and through the brief's `Requires=` that would also stop the vendor agent.
- `%systemd_postun_with_restart` on the registration service would restart the agent on every upgrade of our package.
- dnf does not check signatures on local RPM files by default, so "install with signature checking on" needs a signed repository.
- AlmaLinux presets disable third-party units, so a vendor package that relies on `%systemd_post` never starts.

CI still has to confirm the first two.

**The maintainer decided**, over several rounds:
- The vendor package installs without enabling or starting the agent. Started anyway, it runs and reports itself unregistered.
- Its control tool separates registering from starting.
- Our package, `fake-edr-register`, enables both units on first install and runs only the registration. With systemd installed but not running, as in an image build, it only enables. Without systemd it does nothing.
- Removing our package leaves the agent running. The stopping variant is left in the spec as a comment.
- A `--force` flag handles cloned images. The plan states plainly which clones can and cannot be detected locally.
- Installs go through a local signed repository built with `createrepo_c`.
- The agent's status page reports whether it runs under systemd.
- The repo names no real agent product, and does not compare anything to one.

**What the AI got wrong:**

- It told the maintainer that `git push` goes through the `gh` login. It does not: in this dev container, git uses VS Code's forwarded credential helper. This came out when a push succeeded but opening the pull request failed. Claude then found the real cause without reading the token. A harmless request returned 403 with `X-Accepted-GitHub-Permissions: pull_requests=write`, while the same request returned 422 once the maintainer had added this repo to the token.
- The first commit had its co-author footer above the body. It was rebuilt before the push, with the same files.
- The plan named another of the maintainer's projects while describing the removal of a comment that mentioned it. Caught before the commit.
- Two of its proposals were dropped as unnecessary: a stdin option to keep the fake token out of `ps`, and a preset file for the vendor package.

**Milestone 1 result:** `.gitattributes` (`* text=auto eol=lf`) fixed a working tree where every file had CRLF endings from the Windows mount. After normalising, `LICENSE` had no real change. Merged as PR #1, with no CI yet.

## 2026-12-22: Milestone 2, AI workflow and checks

**Asked for:** the milestone table in the plan, then milestone 2: the Claude Code settings, hook, reviewer and skill, the static checks and the first CI job.

**Planned:** the archive's strict unit check was adapted first, because the new layout breaks one of its assumptions. The drop-in for the vendor's unit lives in `fake-edr-register/`, while the unit itself lives in `fake-edr/packaging/`. Every check got a test that makes it fail on purpose, following the archive's lesson that a check which cannot fail proves nothing:
- The CRLF and executable-bit checks were tried on a staged CRLF file and on scripts staged without the bit.
- The edit hook was tried on a bad file of each kind.

The planned `add-live-test` skill became `finish-milestone`, because live tests only arrive in milestone 3, while the definition of done applies from now on.

**What the AI got wrong:**

- `systemd-analyze --help | grep -q` under `pipefail` can fail when `grep` exits early, which would silently choose the wrong check mode. The editor's newer ShellCheck reported it; the dev container's older one did not.
- The self-test claimed, untested, that EL8 cannot catch a `Requires=` pointing to a missing unit. Claude checked it, found that systemd 252 catches it in both modes, and removed the claim. The EL8 job in milestone 3 will settle it for systemd 239.
- A test loop of its own printed exit status 0 for every case, because a command substitution reset `$?` before it was read. Spotted before drawing any conclusion from it.
- Found by the separate review agent before the first push, and reproduced by Claude:
  - `check.sh` never found drop-ins: an alternation in `find -regex` only ever matched its first branch.
  - Behind that, a `sed` would have turned a drop-in's path into the repo root, so the fix alone would have checked nothing while printing `ok`.
  - A `#!` line anywhere in a file, such as a Markdown example or an RPM scriptlet, made it count as a shell script. That would have broken CI as soon as the specs arrive.
  - The fixes moved directory discovery into `verify-units.sh --all`, with self-test cases that fail when discovery or the build-output exclusion is broken. Both were checked against deliberately broken copies.

**Left as they are,** each with the reason:
- `set -e` does not apply inside functions called with `||`. The reviewer found no way this could give a false pass.
- Programs the repo provides are matched by name only.
- The Dockerfile says CI covers EL8 and EL10, which becomes true in milestone 3.
- The deny rules stop the Read tool from opening the `gh` login, but a shell command could still read it. Claude did not change the permission rules on its own; that is the maintainer's call.

**CI:** the static job passed on its first run, in about a minute, on the pull request and again on `main` after the merge. The log was read to confirm that every check really ran and that only the Go, boundary and rpmlint checks were skipped. The maintainer then made it a required check.

## 2026-12-22: Milestone 3, the fake-edr vendor package

**Asked for:** the vendor package. That meant the agent and its control tool, the unit and the configuration, the signed RPM and local signed repository, and live tests on AlmaLinux 8, 9 and 10.

**Planned:** Claude checked the facts the design rests on before writing code:
- AlmaLinux 9's presets end in `disable *`.
- EL9 compresses RPM payloads with zstd by default, which EL8 cannot read, so the package pins xz.
- `createrepo_c` is in AppStream.

The agent was smoke-tested by hand in the dev container before packaging. Every package variant was checked with `rpm -K` before the tests relied on it.

**What the AI got wrong:**

- `path.Base("")` returns `"."`, so the agent would have reported its unit as `"."` when run outside a service. Spotted while writing the code.
- `gofmt` found an unformatted test file that the edit hook should have caught. The hook did not run, because hooks load when a session starts and this session started before the hook existed.
- `VENDOR.md` named the registration package, which breaks the vendor boundary. `check.sh` caught it, which also confirmed that the boundary check can fail.
- A glob meant for release 1 (`*-1.*.rpm`) also matched release 2, because the version `1.0.0` contains `-1.`.
- The exit codes for "configuration problem" and "no systemd" had been the wrong way round in the plan. The code uses the conventional 78 (`EX_CONFIG`) and 69 (`EX_UNAVAILABLE`), and the plan was corrected.
- Found by the separate review agent before the first push, and reproduced by Claude:
  - **The tampered-package test did not test the signature.** Claude had changed a byte in the payload. dnf checks the signature from the header alone, so the package would have got past that check and failed later, at unpacking. `rpm -K` had flagged the file, which is why the mistake looked fine; dnf does not take that path. The tamper step now changes a byte of the signed header. rpm's own header check then reports `Header V4 RSA/SHA256 Signature … BAD`, and the test requires that kind of message.
  - **The scriptlets did nothing on EL8.** The package is built once, on EL9, where the `%systemd_*` macros expand to calls to `systemd-update-helper`. EL8's systemd 239 does not have it. Removal would have left the agent running and enabled, and an upgrade would never have restarted it. No test covered either case. The spec now uses plain `systemctl`, guarded so that nothing starts or reloads without a running systemd. The new scenario 14 upgrades and removes the package on every release.
  - **`%post` had no `daemon-reload`,** which CLAUDE.md requires.

**A consequence for milestone 4:** the brief wants `%systemd_post`/`%systemd_preun` in the registration package's spec. That only works if that package is built on each release. This is an open question in the plan.

**Left as they are,** to be checked in the first CI run:
- The unit waits for `network-online.target`, which could slow down starts in a container.
- `curl` and `find` are expected in the init images; `run-live.sh` now names any tool that is missing.

**CI:** the live tests passed on their first run, on AlmaLinux 8 (systemd 239), 9 (systemd 252) and 10 (systemd 257), in about a minute and a half each. The logs were read to confirm that every check ran:
- dnf refused the unsigned package with "is not signed" and the tampered one with "GPG check FAILED".
- The upgrade restarted the agent with release 2, and removal disabled it.
- The unit-check self-test passed on systemd 239. That settles the open point from milestone 2: EL8's host mode does catch a `Requires=` that points to a missing unit.
- The network wait did not slow anything down, and no test tool was missing.

The static job failed instead. The new RPM build step ran `go build`, which stamps git information into the binary. In CI the checkout belongs to another user, so git refused and the build stopped with `error obtaining VCS status: exit status 128`. The live jobs had built without trouble, because their build container has no git and Go then skips the stamp. Claude reproduced the failure by pointing `GIT_DIR` at nothing, and fixed it with `-buildvcs=false`: the packages should not depend on git anyway.

## 2026-12-22: Milestone 4, the fake-edr-register package

**Asked for:** the deliverable. That meant the registration script, its oneshot service, the drop-in for the vendor's unit, the demo token, the RPM, and live tests for scenarios 0b, 2a–7, 9, 10, 12 and 13.

**Planned:** the maintainer decided before the work started that fake-edr-register is built on each release, so its `%systemd_*` macros match the systemd it installs on. fake-edr stays built once, on EL9. CI jobs stay parallel. Claude then split the live tests into suites, each in a fresh container, because the scenarios need different starting points: the agent stopped, the agent running, a wrong token in place before install, and no systemd at all.

**What the AI got wrong:**

- **The vendor's control tool would have logged the token.** While planning the token-never-logged test, Claude noticed that journald stores the sending process's command line in the trusted field `_CMDLINE`. `fake-edrctl management token set TOKEN` wrote a journal entry, so the token would have been in the journal. This was fixed in fake-edr before any registration code existed: `token set` no longer writes to the journal, and a Go test asserts it.
- **The first script test leaked the token into its own output.** The stub `fake-edrctl` recorded its fourth argument, meant to be `--force`, but that argument was the token. The test's own guard caught it: every case fails if the token appears in the output.
- ShellCheck rejected the test's style (conditions in single quotes, evaluated later). The test was restructured.
- **`check.sh` would have stopped linting the new package without saying so.** Its release filter compared the release with `1`, and the new package's release is `1.el9`. Spotted while wiring the build in.
- Found by the separate review agent before the first push:
  - **Every live test had lost its exec bit, vendor suite included.** Claude set the bits, then ran `git reset` to split the work into commits, which dropped them. `check.sh` had passed before the reset and was not run again before committing. Every suite would have failed with "Permission denied". Lesson: run `check.sh` on what is actually committed.
  - **`journalctl -b` cannot tell the boots apart in a container.** `podman restart` keeps the host kernel's boot ID, so "this boot" after the reboot would also have returned the events from before it. Three after-reboot checks would have failed on every release. The suite runner now saves a journal cursor before the reboot.
  - **An empty `/etc/machine-id` would have made every boot re-register.** The marker would have stored an empty ID, and every later run would have taken the clone path. The script now refuses to run without a valid machine ID.
  - **A test hook was shipped in a root script.** An environment variable could move the paths for the token and the marker. It was removed: the test now runs a copy with four path lines changed, and checks that only those changed.
  - **After removal, the registration service stayed "active" without a unit file** until the next reboot. `%postun` now stops it after the `daemon-reload`, once the drop-in is gone and stopping it cannot stop the agent.
  - **CI could have skipped the script tests without anyone noticing.** It now sets `REQUIRE_SCRIPT_TESTS=yes`, so a skip there fails the job.
  - Noted for milestone 5: with `dnf --installroot` on a host where systemd runs, `%post` would see the host's systemd.
  - Dismissed: the review suggested a different model name in the commit trailers. The trailer follows the session's attribution instruction.

**Not testable here:** the dev container has no systemd as PID 1 and no podman, so none of the new live suites has run yet. Locally, the script tests (16 cases), the strict unit check, rpmlint on both packages and a syntax check of the built scriptlets all passed. Two mutations were tried: retrying a rejected token, and printing the token. The script tests failed on both.

**CI:** it took four runs to get green, and two of the fixes along the way were wrong.
- **Run 1:**
  - The static job failed because sudo does not work in its rootless container. The new `REQUIRE_SCRIPT_TESTS` guard turned that into a failure instead of a silent skip, as the review intended. The job now runs `check.sh` as root, and the script tests run their not-root case as nobody.
  - The bad-token suite found no "rejected" event on AlmaLinux 8 and 9, although the journal dump showed the entry. Claude blamed `journalctl -n 0 --show-cursor` and changed how the cursor is taken.
- **Run 2:** the bad-token failure was unchanged. Claude then blamed a race with journald and added `journalctl --sync`. The no-systemd suite also failed on AlmaLinux 10, because the before-reboot cursor was now saved in a container without a journal (Claude's own change from run 1). Claude added a diagnostic that prints what the journal holds whenever an event check fails.
- **Run 3:** the diagnostic settled it. The same cursor without a field match returned the "rejected" entry. On systemd 239 and 252, `journalctl --after-cursor` combined with a field match skips the first matching entry; 257 does not. The tests now read everything after the cursor and filter in jq. Two queries in the force-and-retry test had the same bug, and would have lost the first retry. The comments describing the two wrong diagnoses were corrected. The maintainer chose to keep `--sync` as a safeguard.
- **Run 4:** everything passed on AlmaLinux 8.10 (systemd 239), 9.9 (252) and 10.3 (257). The logs were read to confirm that all five suites ran on each release. They show the retry delays of 2 then 4 seconds, the registration finishing before the agent started, the forced registration, the token absent from the journal, logs and `/status`, and only "already registered" after each reboot.

**Lesson:** the first two fixes went in on a theory, without evidence. Adding the diagnostic first would have saved a round trip. When CI fails in a way that can't be reproduced locally, make the test print what it saw before changing anything.

**Also asked:** the maintainer noticed that the sign step was slow on one run and asked about running gpg headless. Measured, key generation takes about a second; on that run the time went to `dnf install` on a slow runner. gpg already ran with `--batch` and an empty passphrase. Two messages were Claude's own doing and are gone now: the trustdb notice, caused by `--no-auto-check-trustdb`, and an `rpmsign` warning about `GPG_TTY`.

## 2026-12-23: Milestone 5, the golden image

**Asked for:** scenario 11, a golden image whose clones each register once, as themselves, at first boot; and `docs/GOLDEN-IMAGE.md`. Also the milestone 4 review's open point: with `dnf --installroot` on a host where systemd runs, would `%post` see the host's `/run/systemd/system` and act on the host?

**Planned:** Claude doubted the installroot worry: rpm runs scriptlets chrooted into the install root, where `/run` is empty. Instead of changing `%post` on that theory, a new live suite, `installroot` (scenario 11b), tests it on a real systemd host and checks both sides. The golden image needs podman on the runner, so it got its own runner, `run-golden-image.sh`, and its own CI job, `Golden image (AlmaLinux 8|9|10)`. The build-and-sign steps and the podman helpers moved out of `run-live.sh` so both runners share them.

**What the AI got wrong:**

- `podman commit` takes the command of the committed container as the image's CMD. The badly cleaned image was made by committing a container that ran `truncate`, so the clone would have booted into `truncate` instead of systemd. Spotted while writing; the commit now keeps the original CMD.
- `fake-edrctl management status` exits 1 both for "not registered" and for an unexpected error. The first image check accepted exit 1 alone. It now also requires the text `not registered`.
- Found by the separate review agent before the first push:
  - **Every golden-image job would have failed at the first boot.** The image's dnf configuration names the test repository, which was mounted during the build but not when the containers booted. The test-tools install then fails on a repository it cannot read. The reviewer reproduced it with the real EL8, 9 and 10 image filesystems. The clones now get the repository mounted too.
  - **The empty-machine-ID check could not fail.** The `N-init` images already ship an empty machine ID, so removing the cleanup step would have left the test green. The Containerfile now writes an ID first, as a real build machine would have one.
  - **The doc claimed that every step was tested.** It now names what is not: `docker build`, a plain chroot, the journal cleanup and the `token clear` recovery.
  - **An installroot root gets a machine ID** from the systemd package installed into it. The doc did not say so, and a root captured without emptying it would give every clone the same ID, which is the case that cannot be detected. The doc says so now, and the suite prints the size of that file.
  - "A plain chroot" hides the host's systemd only if the host's `/run` is not bind-mounted into it. Reworded.
  - Two journal checks reported "ok" if `journalctl` or `jq` failed. They now fail.
  - `podman build -q` hid the build's output in the logs. Dropped.
- **Confirmed by the review:** the reviewer ran each release's own dnf in its real image filesystem with `/run/systemd/system` present outside, and `%post` took the image-build branch on all three. The spec was not changed. That experiment had no systemd as PID 1 and no signature checks; CI settles those.

**Not testable here:** the dev container has no podman and no systemd as PID 1, so none of the new tests has run yet.
