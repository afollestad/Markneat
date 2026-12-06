## Repo-Local Workflows

- `.agents/checks` holds checks for PR reviewers such as Copilot: one flat `*.md` per check, with `name` and `description` frontmatter.
- `.claude/checks` and `.codex/checks` link to `.agents/checks`, and `.claude/skills` and `.codex/skills` to `.agents/skills`; keep each a link, never a folder of its own, so every agent sees one copy.
- Local self review uses the global `/self-review-diff` skill.
