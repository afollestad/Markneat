## CI Scripts

These instructions cover the CI scripts under `scripts/ci/`; `RELEASING.md` documents the release process, the publish gate, and secrets. `scripts/AGENTS.md`'s shell conventions apply here too.

- **Keep YAML thin.** Put logic here and keep `.github/workflows/*.yml` as orchestration.
- **Keep both workflows on the same runner label and `DEVELOPER_DIR`**, so releases build on the validated toolchain.
- **Protect secrets.** Never print secret values, enable shell tracing, or write signing material outside `$RUNNER_TEMP`.
- **Keep the release's entitlements exactly `Config/Entitlements/Markneat.entitlements` plus the profile's identifiers, and each extension's exactly its file in `Config/Extensions/`.** `verify-release-app.sh` compares them whole, so an entitlement the template lacks, such as `get-task-allow`, fails the release.
- **Fail before publishing.** Validate the version, tag, signatures, notarization, and packages before creating the tag or GitHub Release; only push-triggered `release` runs may do either.
- **Let `detect-release-version.py` own the mode**, including the `RELEASES_ENABLED` gate. Workflows only compare its outputs and never recompute them from `github.event_name` or the variable.
- **Read the bundle and dSYMs from `$EXPORT_PATH`.** Only `build-release-app.sh` sources `scripts/lib/common.sh`, so `.build/` layout stays with `scripts/build.sh`.
- **Ship a dSYM for every executable.** Release builds strip the app and its extensions, and `create-dsym-zip.sh` fails on any executable in `Contents/MacOS` or an extension without a matching dSYM in `dsyms_path`, so one added later can't ship without it.
- **Release assets feed the in-app updater.** Follow `Sources/MarkneatKit/Updates/AGENTS.md` before renaming, repackaging, or un-notarizing `Markneat.app.zip`.
- **Upload canaries from `stage-canary-app.sh`'s staging directory, never as a ZIP or the bundle path**, so a browser download expands straight to `Markneat.app`; `actions/upload-artifact` keeps file modes but drops the root folder and flattens symlinks.
- Cover script behavior with `*_tests.py`, which a full `./scripts/test.sh` runs.
- Keep Python compatible with 3.9, macOS's own `python3`, via `from __future__ import annotations`.
