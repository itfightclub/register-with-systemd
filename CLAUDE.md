# register-with-systemd

Shows how to register a third-party agent that ships as a vendor-signed RPM with its own systemd unit, without editing the vendor's package. Read `docs/PLAN.md` for the layout, design, test plan and decisions.

- `fake-edr/` stands in for the vendor's package: the `fake-edr` RPM, the daemon and `fake-edrctl`.
- `fake-edr-register/` is the deliverable: the `fake-edr-register` RPM, its oneshot service, the drop-in and the registration script.
- The repo and the local dnf repository are both called `register-with-systemd`.

## Commands

| Command | Where | What |
|---|---|---|
| `scripts/check.sh` | Dev container, CI | Every static check. Run before every commit |
| `scripts/verify-units.sh PATH...` or `--all` | Dev container, CI | Strict unit check for files or directories, or every directory in the repo that holds units |
| `scripts/test-verify-units.sh` | Dev container, CI | Proves the unit check rejects bad units for the right reason |
| `scripts/check-no-secrets.sh [DIR]` | Dev container, CI | Fails on GitHub tokens and private keys |
| `scripts/test-fake-edr-register.sh` | Dev container, CI (needs password-less sudo) | Tests the registration script's logic with a stub `fake-edrctl` |
| `scripts/build-rpms.sh vendor\|register\|all OUTDIR` | Dev container, CI | Builds releases 1 and 2 of the chosen RPMs, unsigned |
| `scripts/sign-and-publish.sh OUTDIR` | Dev container (needs `createrepo_c`), CI | Signs with a throwaway key and publishes the good, unsigned and tampered test repositories |
| `scripts/build-test-repo.sh 8\|9\|10 OUTDIR` | CI runner only | Builds fake-edr on EL9 and fake-edr-register on the release, then signs and publishes the test repositories, each in a throwaway container |
| `scripts/run-live.sh 8\|9\|10 [SUITE...]` | CI runner only | Builds the test repositories, then runs each suite in `tests/live/` in a fresh container, with a reboot |
| `scripts/run-golden-image.sh 8\|9\|10` | CI runner only | Scenario 11: builds a golden image, checks it, boots two clones and a badly cleaned clone |

The dev container cannot start units: systemd is not PID 1 and there is no podman. Live tests run only in CI. Live tests are `tests/live/SUITE/NN-name.sh` (before the reboot) and `NN-name.after-reboot.sh`, using `scripts/live-lib.sh`; each suite starts in a fresh container, and each must fail when its feature is broken. When a milestone's work is complete, use the `finish-milestone` skill; reviews use the `reviewer` agent.

## The boundary

`fake-edr/` is treated as code we received from a vendor. Nothing in it may refer to `fake-edr-register`, and nothing in `fake-edr-register/` may change a file that the `fake-edr` package owns. Every link between the two, including `Requires=`, `After=`, enabling units and overrides, lives in `fake-edr-register/`, under `/etc`. `rpm -V fake-edr` must stay clean.

## Conventions

- Supported: AlmaLinux 8, 9 and 10. EL8 is the floor: systemd 239, Bash 4.4, rpm 4.14. No Bash 5 features such as `EPOCHSECONDS` in anything that runs on the target.
- Check the real EL package, not the upstream version number: Red Hat backports features (for example `Type=exec` on EL8).
- Go code in `fake-edr/` uses the standard library only and builds static (`CGO_ENABLED=0`).
- Never trust a plain `systemd-analyze verify`: it exits 0 on a misspelled directive.
- Install units with `install -m 0644`. The working tree is a Windows mount where every file may show as 0777.
- Git ignores mode changes here, so mark new scripts with `git add --chmod=+x FILE`.
- Text files are stored with LF endings (`.gitattributes`); do not reintroduce CRLF.
- Packages that ship or remove units or drop-ins run `systemctl daemon-reload` in `%post` and `%postun`.
- Commits follow Conventional Commits 1.0.0 (https://www.conventionalcommits.org/en/v1.0.0/): `type(optional scope): description`, then a body and footers. Keep them small; one branch and pull request per milestone.

## Guardrails

- **Never name or allude to any real EDR, security or monitoring agent, or its vendor**, anywhere in the repo: code, comments, configs, fixtures, docs, commit messages and pull requests. Do not describe anything here as being like, modelled on or compatible with a real product. Describe behaviour in generic terms ("a typical vendor agent"). This rule is deliberately generic. Do not add a list of names to enforce it, because such a list would break the rule itself.
- No employer code, internal hostnames, configs or names anywhere, including fixtures.
- Say a unit "works" only after it has been started. A unit that only passed static checks is "verified". Report a test that cannot run as skipped, never as passed.
- Ask before adding a dependency.
- Never put a real credential in the repo, a command line or a log, and never read or print the `gh` login. The demo token is deliberately fake. No program may log it.
- Signing keys are throwaway, generated in CI, and never committed.
- Never push, tag or publish without explicit approval.
