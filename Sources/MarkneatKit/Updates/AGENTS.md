## App Updates

These instructions cover the updater under `Sources/MarkneatKit/Updates/`: release lookup, download, staging, and the install helper. The declarations document their own mechanism (no-cache downloads, which releases contribute notes, staged-metadata cleanup, rollback).

- **Keep the release contract in `DEVELOPMENT.md` (Releases) in step with `GitHubAppUpdateReleaseClient`, the stager, the download buttons in the README and on the website (`#release-link` in `index.html` on the `gh-pages` branch), and the `scripts/ci/` scripts that tag, package, notarize, and publish releases.**
- **A release must be Developer ID–signed by the running app's team and pass Gatekeeper**, or the stager rejects it. Debug builds only check (`Sources/Markneat/ViewModels/UpdatesModel.swift`), and `.build/` builds can never install.
- **Releases stay public.** The release client is unauthenticated; never add a token or `gh` path that would put credentials in the app.
- **Installing quits Markneat, so only the person starts it**; automatic checks never download or install. The app holds the install helper until the quit goes ahead (`UpdatesModel.quitDecided`, `Sources/Markneat/ViewModels/UpdatesModel.swift`): a helper started earlier installs on whatever quit comes next.
- Tests never reach GitHub or run `ditto`, `codesign`, or `spctl`: inject `URLProtocol` stubs and a `CommandRunning` stub; an ephemeral `AppStorageProfile` gets an offline release client.
