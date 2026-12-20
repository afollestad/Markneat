#if DEBUG
import Foundation
import MarkneatKit

/// A debug launch into one of the website's demo scenes, read from the launch arguments `-DemoScene <scene>`,
/// `-DemoTheme light|dark`, and `-DemoLocked YES`, which each app's `run.sh --demo` and `screenshots.sh` pass. The app
/// then runs over throwaway storage (`AppStorageProfile.demo()`) seeded by `DemoSeed`, never the developer's workspaces
/// or settings.
package struct DemoLaunch {
    /// The copy of the debug app demos run as; `demo_bundle_id` in `scripts/lib/demo.sh` too.
    package static let bundleIdentifier = "com.afollestad.markneat.shots"

    package let scene: DemoScene
    /// Settings ▸ Appearance ▸ Theme for the run; `nil` leaves it following the system.
    package let theme: AppTheme?
    /// Only the Mac's screenshots lock a demo.
    package let isLocked: Bool

    /// `nil` for an ordinary launch. Read once, so the services and the windows agree for the whole run.
    package static let current = DemoLaunch(arguments: ProcessInfo.processInfo.arguments)

    package init?(arguments: [String]) {
        func value(of option: String) -> String? {
            guard let index = arguments.firstIndex(of: "-\(option)"), index + 1 < arguments.endIndex else {
                return nil
            }
            return arguments[index + 1]
        }
        guard let name = value(of: "DemoScene") else {
            return nil
        }
        // Never fall back to an ordinary launch, which would show (and could change) the developer's own workspaces.
        guard let scene = DemoScene(rawValue: name) else {
            fatalError("Unknown demo scene “\(name)”; expected one of \(DemoScene.allCases.map(\.rawValue)).")
        }
        self.scene = scene
        theme = switch value(of: "DemoTheme") {
        case "light": .light
        case "dark": .dark
        default: nil
        }
        isLocked = value(of: "DemoLocked") == "YES"
    }

    /// Readies services made over `AppStorageProfile.demo()` and seeds them with the scene. Runs before any window
    /// exists, so the router's restore opens the seeded workspace and file.
    @MainActor
    package func prepare(_ services: AppServices) {
        // Only locked: an open demo's sidebar would lose the keyboard on every file it opens.
        services.demo = DemoWindows(showsImageHandle: scene == .editing, focusesEditor: isLocked)
        services.settings.update { settings in
            // Underlined place names would mark every capture.
            settings.checksSpelling = false
            if let theme {
                settings.theme = theme
            }
        }
        do {
            try DemoSeed.seed(scene, into: services)
        } catch {
            fatalError("Couldn't seed the demo workspace: \(error)")
        }
    }

    /// Tells the iOS and watch `screenshots.sh` the app is in front, which they wait for: a fresh install may still show
    /// the home screen.
    @MainActor
    package func markShown(in services: AppServices) {
        let marker = services.profile.applicationSupportDirectory.appendingPathComponent("shown")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
    }
}
#endif
