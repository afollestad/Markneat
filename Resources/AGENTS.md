## Bundle Resources

These instructions cover the app bundle inputs under `Resources/`.

- These are not SwiftPM resources; `scripts/build.sh` copies `Info.plist`, makes each extension's bundle around its `<product>-Info.plist`, and compiles `Assets.xcassets` and `AppIcon.icon` with `actool`, the catalog once more for the extensions.
- `Info.plist` is the version source (`CFBundleShortVersionString`, `CFBundleVersion`). Read the running version from the bundle at runtime; never restate it.
- Keep `CFBundleExecutable` equal to the SwiftPM executable product name in `Package.swift`, in an extension's plist too, where `NSExtensionPrincipalClass` also starts with it.
- **Give an extension's plist no version or minimum macOS keys, and an identifier under `com.afollestad.markneat.`;** `scripts/build.sh` adds the app's versions and moves the identifier under the debug build's.
- Leave icon and accent keys out of `Info.plist`; `scripts/build.sh` merges them from actool's output.
- Keep the Markdown extensions under `UTImportedTypeDeclarations` equal to `MarkdownFileTypes.extensions` (`Sources/MarkneatKit/IO/MarkdownFileTypes.swift`), which decides what the sidebar and search treat as Markdown.
- Keep the minimum macOS version in step across `LSMinimumSystemVersion`, the `Package.swift` platforms, and actool's `--minimum-deployment-target` in `scripts/build.sh`.
- Edit `AppIcon.icon` with Icon Composer. **Never hand-edit `AccentColor.colorset`;** rerun `./scripts/accent-from-icon.sh` after an icon change, which keeps the icon's crimson and solves only the lightness the contrast rules in `scripts/lib/accent-from-icon.swift` need.
