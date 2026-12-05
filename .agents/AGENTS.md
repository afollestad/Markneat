## Repo-Local Workflows

- `.agents/checks` holds checks for PR reviewers such as Copilot: one flat `*.md` per check, with `name` and `description` frontmatter.
- `.claude/checks` and `.codex/checks` link to `.agents/checks`. A first repo-local skill goes in a `skills` folder here, with matching links added in the same change so none dangles.
- Local self review uses the global `/self-review-diff` skill.
