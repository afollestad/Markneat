## App Updates

- **Keep the release contract in `DEVELOPMENT.md` (Releases) in step with `Updates/GitHubAppUpdateReleaseClient.swift`, the stager, the download buttons in the README and on the website (`#release-link` in `index.html` on the `gh-pages` branch), and `scripts/ci/`'s release scripts.**
- **Never give the release client a token or a `gh` path:** releases stay public, and credentials would ship in the app.
- **Never let an automatic check download or install.** Installing quits Markneat, so only the person starts it.
