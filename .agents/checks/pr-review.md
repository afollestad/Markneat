---
name: pr-review
description: What to flag when reviewing a Markneat pull request
---

Read every `AGENTS.md` in the repo, since a rule's owner is often a folder the change didn't touch, then flag, most severe first and with file and line references:

- Bugs, unhandled edge cases, and regressions in whatever depends on what changed.
- A rule in those files that the change breaks, such as changing one of two files a rule says to change together.
- **Document fidelity:** anything that could change the bytes of a Markdown file the user didn't edit, or lose text the user typed.
- Concurrency: main-actor assumptions in code AppKit or TextKit calls off the main thread.
- Performance on large documents, against the targets in `DEVELOPMENT.md` (Benchmarks), and on large folders.
- Dead or stale code, including code elsewhere that the change leaves unused.
- Behavior changed without a unit test, or UI changed without snapshots in both light and dark.
- Comments: a missing non-obvious why, or ones over the root `AGENTS.md` Code Style budget (restated signatures, case inventories, repeated reasons).
- `AGENTS.md` guidance that is missing, stale, redundant or oversized, or that restates code, per the root `AGENTS.md` Keep Guidance Current rules.
- A `swiftlint:disable` or a `.swiftlint.yml` change that the root `AGENTS.md` Lint rule bans.
- Accessibility gaps in UI changes: labels, roles, states, keyboard focus, and contrast.

When nothing needs flagging, say so, and name what the diff alone couldn't confirm.
