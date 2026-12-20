## Scripts

`scripts/ci/AGENTS.md` adds the CI scripts' rules.

- Expand possibly empty arrays as `${array[@]+"${array[@]}"}`; macOS's bash 3.2 treats a bare empty expansion as unbound under `set -u`.
- Launch demo scenes only through `scripts/lib/demo.sh` on the Mac, `install_ios_demo_app` (`scripts/lib/ios.sh`) on iOS, and `install_watch_demo_app` (`scripts/lib/watch.sh`) on the watch, whose app copies keep a demo's state out of the dev build's.
- Keep honoring `CI=true` (setup skips the hooks, and `desktop/test.sh` writes and checks test event streams); the workflows in `.github/workflows/` run `setup.sh`, `lint.sh`, and the build and test scripts unchanged.

### Desktop

- Keep `.app` layout knowledge in `scripts/desktop/build.sh`; other scripts find the bundle and release dSYMs through `app_path` and `dsyms_path`.
- **Give an app extension no network entitlement** (`Config/Extensions/`): a preview or thumbnail must never reach the web.
- **Give the thumbnail extension no file access beyond the sandbox's own:** Finder makes thumbnails for files nobody chose, so reading beside one would make macOS ask for its folder unprompted.
- **Give the app iCloud and push entitlements only beside a profile `scripts/lib/provisioning_profile.py` checked:** macOS won't launch an app whose profile doesn't cover what it claims.
- Run both Python suites `./scripts/desktop/test.sh` runs (it skips them when filtered) after changing `scripts/lib/provisioning_profile.py`, its test fixtures, or `Config/Entitlements/`: `scripts/ci`'s tests import the fixtures too.

### iOS and watchOS

- **Generate the Xcode project through `generate_ios_project` (`scripts/lib/ios.sh`) before every `xcodebuild` call:** it sets the package name the app reaches the package's `package` declarations under.
- Pass `ios_build_settings` (`scripts/lib/ios.sh`, which says why) to every `xcodebuild` that builds.
- Run tests and snapshots only on the simulators `ios_simulator <name> test` and `watch_simulator <name> test` make; the baselines are tied to those devices and their `ios_test_runtime` or `watch_test_runtime`.
