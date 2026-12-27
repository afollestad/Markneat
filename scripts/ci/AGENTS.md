## CI Scripts

`RELEASING.md` documents the release process, the publish gate, and secrets.

- **Keep YAML thin.** Put logic here and keep `.github/workflows/*.yml` as orchestration.
- **Never print secret values or enable shell tracing, and write signing material only under `$RUNNER_TEMP`.**
- **Keep the release's entitlements exactly `Config/Entitlements/Markneat.entitlements` plus what `signed_entitlements` (`scripts/lib/provisioning_profile.py`) adds, and each extension's exactly its file in `Config/Extensions/`, an empty App Group list there standing for the app's (`shared_entitlements`):** `verify-release-app.sh` compares them whole.
- **Name no signing secret in a job that installs a tool from npm, Homebrew, or another registry, or restores an Actions cache:** any step can read every secret its job names, and any job on `main` can save a cache.
- **Fail before publishing.** Validate the version, tag, signatures, notarization, and packages before creating the tag or GitHub Release; only push-triggered `release` runs may do either.
- **Let `detect-release-version.py` own the mode**, including the `RELEASES_ENABLED` gate. Workflows only compare its outputs and never recompute them from `github.event_name` or the variable.
- **Read the bundle and dSYMs from `$EXPORT_PATH`.** Only `build-release-app.sh` sources `scripts/lib/common.sh`, so `.build/` layout stays with `scripts/desktop/build.sh`.
- **Release assets feed the in-app updater.** Follow `Sources/MarkneatKitMac/AGENTS.md` (App Updates) before renaming, repackaging, or un-notarizing `Markneat.app.zip`.
- Keep Python compatible with 3.9, macOS's own `python3`, via `from __future__ import annotations`.
