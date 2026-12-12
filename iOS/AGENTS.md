## iOS App

- **Change `project.yml`, never the generated `MarkneatMobile.xcodeproj` or `MarkneatMobile/Info.plist`;** both are rewritten on every script run.
- **Link the package's libraries into the app only:** a module the test bundle links too makes Xcode build the package as frameworks, which warns and fails `scripts/ios/test.sh`.
- Shared logic is tested once, on the Mac; `MarkneatMobileTests` covers only the iOS app's own code, under `Tests/AGENTS.md`'s rules.
- Record snapshot baselines only through `./scripts/ios/snapshots.sh`.
