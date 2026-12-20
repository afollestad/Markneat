## iOS App

- `Sources/MarkneatUI/Views/AGENTS.md` holds the SwiftUI rules that bind the views here too. The watch, which links no `MarkneatUI`, skips `.help` (it has no pointer), takes the accent from its asset catalog (`.tint`, `Color.accentColor`), as `assertWatchSnapshot` does, and defines colors for dark only: watchOS has no light appearance.
- **Change `project.yml`, never the generated `MarkneatMobile.xcodeproj` or a target's `Info.plist`;** all are rewritten on every script run.
- **Mirror a change to the iOS app's launch, backgrounding, or questions (`MobileAppDelegate`, `MobileServices`, `MobileSystem`) in the watch's (`WatchAppDelegate`, `WatchServices`, `WatchSystem`), and the reverse:** the apps share `AppServices`, not this wiring. Only the watch refreshes in the background (`MarkneatWatch/BackgroundRefresh.swift`), for its complications.
- **Never link the test bundle to a package library the app links too:** Xcode then builds the package as frameworks, which warns and fails `scripts/ios/test.sh`.
- Shared logic is tested once, on the Mac; `MarkneatMobileTests` and `MarkneatWatchTests` cover only their app's own code, under `Tests/AGENTS.md`'s rules.
- Record snapshot baselines only through `./scripts/ios/snapshots.sh` and `./scripts/watch/snapshots.sh`.
- **Make a test's window key only when the test fails without it:** on an iPad with a hardware keyboard, a key window holding the keyboard leaves its shortcuts bar standing after it hides, and the next snapshot makes room for it.
- **Never give the rendered view's canvas (`MarkneatMobile/Rendered/BlockListUIView.swift`), or any view as tall as the document, a `draw(_:)`:** UIKit backs it with one bitmap that size. Draw over the canvas from a view following the viewport, as its chrome does.
- **Leave every view on the rendered view's canvas taking no touches, unless it's a control (the front matter header):** the canvas's `UITextInteraction` ignores touches landing on another view. Move a sideways scroller's drag to the canvas (`CodeBlockUIHost`).
- **List any control added to the rendered view or its canvas, other than a `ListOverlay`, in `BlockListUIView.accessibilityElements` (`MarkneatMobile/Rendered/BlockListUIView+Accessibility.swift`):** the list names its elements itself, and the canvas, being VoiceOver's one element over the document, hides its subviews.
