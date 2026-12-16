---
name: add-chapter
description: Add a guide chapter with its runnable example and live test, in this repo's standard shape. Use when starting or scaffolding a new chapter.
---

# Add a chapter

Input: the chapter number and topic, for example `03 timers`. Read that chapter's row and notes in `docs/PLAN.md` first.

1. **Check the previous chapter is done** by the definition in `CLAUDE.md`. If it is not, stop and say what is missing.
2. **Create a branch** named `docs/NN-name`.
3. **Write the test first.** Copy `templates/test.sh` to `examples/NN-name/test.sh`, fix the `shellcheck source=` line to `../../scripts/live-lib.sh`, and turn the plan's "What the test proves" column into assertions. Test the behaviour itself: for a timer, that the timer fired, not that the service can be started by hand.
4. **Write the example:** the units, and a short `README.md` with the commands to install, try and remove it. Look up each directive in its man page (`man systemd.service`, `systemd.exec`, `systemd.unit` and so on). Put anything newer than systemd 239 in an `-el9.conf` or `-el10.conf` drop-in.
5. **Run `scripts/check.sh`** and show the output.
6. **Write `docs/NN-name.md`** from `templates/chapter.md`. Unit snippets must match the files in `examples/`.
7. **Commit** in small conventional commits, then ask before pushing. Only CI can start the units.
8. **After CI passes, run a separate review** with `/code-review` or a subagent. Ask it to check correctness, deprecated directives, behaviour on EL8, and whether the test could pass when the feature is broken. Fix what it finds.
9. **Add an entry to `docs/AI-WORKFLOW.md`**, including mistakes and who or what caught them.
