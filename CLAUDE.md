# register-with-systemd

A tested guide to running your own apps under systemd on AlmaLinux 8, 9 and 10. Read `docs/PLAN.md` for scope and decisions.

## Commands

| Command | Where | What |
|---|---|---|
| `scripts/check.sh` | Dev container, CI | All static checks. Run before every commit |
| `scripts/verify-units.sh examples/NN-name` | Dev container, CI | Strict unit check for one example |
| `scripts/run-live.sh 8\|9\|10` | CI runner only | Boots AlmaLinux with systemd and runs every example's `test.sh` |

The dev container cannot start units: systemd is not PID 1 and there is no podman.

## Conventions

- The agent and all scripts are Bash and must run on Bash 4.4 (EL8). No `EPOCHSECONDS` or other Bash 5 features in code that runs on EL8.
- Base units use only directives that systemd 239 (EL8) knows. Newer directives go in a drop-in named `*-el9.conf` or `*-el10.conf`; older releases skip it. Check the real EL package, not the upstream version number: Red Hat backports features, such as `Type=exec` to EL8.
- Never trust a plain `systemd-analyze verify`: it exits 0 on a misspelled directive. Use `scripts/verify-units.sh`.
- Install units with `install -m 0644`. The working tree may show every file as 0777.
- Git ignores mode changes here, so mark new scripts with `git add --chmod=+x FILE`.
- Each chapter is `docs/NN-name.md` plus `examples/NN-name/` with its units, `README.md` and `test.sh`. Use the `add-chapter` skill. Shared test helpers live in `scripts/live-lib.sh`.
- Commits are small and use conventional-commit messages. One branch and pull request per chapter.

## Definition of done for a chapter

1. The example runs and `scripts/check.sh` passes.
2. Its `test.sh` passes in CI on AlmaLinux 8, 9 and 10.
3. The chapter is written.
4. A separate review pass has checked correctness and looked for outdated or deprecated directives.
5. `docs/AI-WORKFLOW.md` has an entry, including what the review found.

Do not start the next chapter before this one is done.

Once a chapter is merged, suggest that the user runs `/clear` before starting the next one. A long session re-reads its whole history on every step. First make sure that anything the next chapter needs is in the repo.

## Guardrails

- Say a unit "works" only after it has been started. A unit that only passed static checks is "verified".
- Report a test that cannot run in a container as skipped, never as passed. SELinux is not tested.
- Public distributions only. No employer code, internal hostnames, configs or names anywhere, including fixtures.
- Explain directives in your own words and link to the man pages. Do not copy blocks of documentation.
- Ask before adding a dependency.
- Never put a credential in the repo, a command line or a log, and never read or print the `gh` login. It lives in the home volume, outside the repo.
- Never push, tag or publish without explicit approval.
