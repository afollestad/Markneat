## Bundle Resources

- `Info.plist` is the version source: read the running version from the bundle, and never restate it.
- Keep `CFBundleExecutable` equal to the SwiftPM executable product name in `Package.swift`, in an extension's plist too, where `NSExtensionPrincipalClass` also starts with it.
- **Give an extension's plist no version or minimum macOS keys, and an identifier under `com.afollestad.markneat.`;** `scripts/desktop/build.sh` adds the app's versions and moves the identifier under the debug build's.
- **Keep `MarkneatURLScheme` equal to the scheme `CFBundleURLTypes` registers,** and change the debug build's in `scripts/desktop/build.sh` with them: widgets build their links from it, and the app takes only those.
- Leave icon and accent keys out of `Info.plist`; `scripts/desktop/build.sh` merges them from actool's output.
- Keep the Markdown extensions under `UTImportedTypeDeclarations` equal to `MarkdownFileTypes.extensions` (`Sources/MarkneatKit/IO/MarkdownFileTypes.swift`), which decides what the sidebar and search treat as Markdown.
- Keep the minimum macOS version in step across `LSMinimumSystemVersion`, the `Package.swift` platforms, and in `scripts/desktop/build.sh` actool's `--minimum-deployment-target` and the App Intents processor's `--deployment-target` and `--target-triple`.
- **Never hand-edit `AccentColor.colorset`;** rerun `./scripts/accent-from-icon.sh` after an icon change.
- `generate_ios_project` (`scripts/lib/ios.sh`) copies `CFBundleShortVersionString` and `CFBundleVersion` from `Info.plist` into the iOS app, its extensions, and the watch app, `UTImportedTypeDeclarations` into the iOS app, and `MarkneatQuickLookPreview-Info.plist`'s `NSExtension` into the preview extension: keep them valid on iOS and watchOS.
