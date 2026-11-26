## Scripts

These instructions cover developer scripts under `scripts/`.

- Start every shell entry point with `#!/bin/bash` and `set -euo pipefail`, keep it executable, and source `scripts/lib/common.sh`, which sets `PATH`, moves to the repo root, and provides `app_path`, `dsyms_path`, and `run_filtered`.
- Keep `.app` bundle layout knowledge in `scripts/build.sh`; other scripts locate the bundle and release dSYMs through `app_path` and `dsyms_path`.
- Route every compiling `swift build` and `swift test` through `run_filtered`, so raw logs land in `.build/logs/` and xcsift's summary in the matching `.toon` file that `test.sh`'s warnings gate reads.
- Expand possibly empty arrays as `${array[@]+"${array[@]}"}`; macOS's bash 3.2 treats a bare empty expansion as unbound under `set -u`.
- Keep honoring `CI=true` (setup skips the hooks), so a future CI workflow can run `setup.sh`, `lint.sh`, `build.sh`, and `test.sh` unchanged.
- Launch demo scenes only through `scripts/lib/demo.sh`, whose copy of the debug app keeps a demo's window frames and preferences out of the dev build's.
- Keep `demo_scenes`, `demo_bundle_id`, and `demo_window_size` in `scripts/lib/demo.sh` matching `DemoScene`, `DemoMode.bundleIdentifier`, and `DemoMode.windowSize`; `DemoModeTests` checks.
- Keep `run.sh`'s `-SyncDevice` argument and its device-number check matching `SyncDevice` (`Sources/Markneat/App/SyncDevice.swift`); `SyncDeviceTests` checks.
- Compile Swift helpers in `scripts/lib/` with `xcrun swiftc` into `.build/tools/` or a script's own work folder; they are not package targets.
- **Give the app iCloud and push entitlements only beside a profile `scripts/lib/provisioning_profile.py` checked.** macOS won't launch an app whose profile doesn't cover what it claims; run `scripts/lib/provisioning_profile_tests.py` after changing the tool or `Config/Entitlements/`.
