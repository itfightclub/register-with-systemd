---
name: finish-milestone
description: Take a milestone of docs/PLAN.md from "code written" to "ready for the maintainer to merge" - checks, a separate review, the AI-WORKFLOW entry, the status table, and the push and PR after explicit approval. Use when a milestone's work is complete, or when the user asks to finish, wrap up or ship a milestone.
---

# Finish a milestone

Work through these steps in order. Do not skip one because it looks done.

## 1. Static checks

Run `scripts/check.sh`. Fix every failure. A check reported as skipped must
be skipped for a reason that is still true: if the part it checks now
exists, the check must run.

New scripts: `git add --chmod=+x FILE`. The working tree is a Windows mount
that hides modes; `check.sh` catches a missing bit, but only after `git add`.

## 2. Separate review

Run the `reviewer` agent on the branch. Give it the milestone's row from the
table in `docs/PLAN.md` and say what changed. For every finding:

- Confirmed: fix it, or explain to the user why not.
- Suspected: verify it (run it, read the source), then fix or dismiss with
  the evidence.

Keep a list of what the review found, for step 4.

## 3. Names, secrets and the boundary

Read the full diff (`git diff main...HEAD`) and the commit messages
(`git log main..HEAD`) yourself:

- No real agent product or vendor is named or alluded to (CLAUDE.md). There
  is deliberately no list of names to grep for; read the text.
- No credentials, keys or tokens other than the deliberately fake demo token.
- Nothing under `fake-edr/` refers to `fake-edr-register`.
- No employer names, code, hostnames or configs.

## 4. Record it

- `docs/AI-WORKFLOW.md`: add a dated entry (today's date, absolute). Use the
  headings of the earlier entries: what was asked for, how it was planned,
  what the AI got wrong and how that was caught (including the review's
  findings), what the maintainer decided, and the CI result once known. Be
  honest: a mistake caught late is still recorded.
- `docs/PLAN.md`: set the milestone's status in the table, and update any
  part of the plan the work changed.
- `CLAUDE.md`: add new commands or conventions.

Commit with Conventional Commits 1.0.0 messages and the co-author footer.

## 5. Push and open the PR, only after approval

Ask the user, in a paragraph of its own: "Can I push the branch BRANCH and
open a pull request into main?" Never push, tag or open a PR without a yes
for this milestone.

After the yes: `git push -u origin BRANCH`, then `gh pr create`. The PR body
lists the changes, how they were tested, what was skipped and why, and ends
with the generated-with line.

## 6. Watch CI and hand over

- `gh pr checks` until every check has finished. Read the logs of any
  failure; fix it on the branch (asking before each push) rather than
  explaining it away.
- Add the CI result to the AI-WORKFLOW entry if it taught something.
- If a CI job is new or renamed, tell the user which check names to add to
  the `protect-main` ruleset (Settings → Rules → Rulesets).
- Tell the user plainly that the PR is ready to merge. Never merge it.
