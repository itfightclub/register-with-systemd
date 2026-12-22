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
