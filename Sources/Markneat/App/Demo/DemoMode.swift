#if DEBUG
import AppKit
import MarkneatEditor
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A debug launch into one of the website's demo scenes, read from the launch arguments `-DemoScene <scene>`,
/// `-DemoTheme light|dark`, and `-DemoLocked YES`, which `scripts/desktop/run.sh --demo` and
/// `scripts/desktop/screenshots.sh` pass to a copy of the debug app. The app then runs over throwaway storage
/// (`AppStorageProfile.demo()`) seeded by `DemoSeed`, never the developer's workspaces or settings.
struct DemoMode {
    /// The window's size, in points; the screenshots are this at 2×. `demo_window_size` in `scripts/lib/demo.sh` too.
    static let windowSize = CGSize(width: 1280, height: 800)
    /// The copy of the debug app demos run as; `demo_bundle_id` in `scripts/lib/demo.sh` too.
    static let bundleIdentifier = "com.afollestad.markneat.shots"

    let scene: DemoScene
    /// `nil` follows the system's appearance.
    let theme: NSAppearance.Name?
    /// For screenshots: the window ignores the pointer and `LocalEventMonitors` drops every key press, so nothing typed,
    /// and no click in the window, changes the scene before its capture. (SwiftUI runs its own `NSApplication` subclass
    /// and ignores `NSPrincipalClass`, so dropping keys in `sendEvent(_:)` isn't an option.)
    let isLocked: Bool

    /// `nil` for an ordinary launch. Read once, so the services and the windows agree for the whole run.
    static let current = DemoMode(arguments: ProcessInfo.processInfo.arguments)

    init?(arguments: [String]) {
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
        case "light": .aqua
        case "dark": .darkAqua
        default: nil
        }
        isLocked = value(of: "DemoLocked") == "YES"
    }

    /// The app's services over freshly wiped demo storage, seeded with `scene`. Runs before any window exists, so the
    /// router's restore opens the seeded workspace and file.
    @MainActor
    func makeServices(profile: AppStorageProfile = .demo(), system: any MacSystem = LiveSystem()) -> MacServices {
        if isLocked {
            LocalEventMonitors.lock()
        }
        // The first-launch question would cover the window, and isn't the developer's to answer for a demo.
        profile.preferences.set(true, forKey: DefaultAppPrompt.askedKey)
        // Captures show excerpts, the same on every Mac, and never wait on the model.
        let mac = MacServices(profile: profile, system: system, summarizer: UnavailableSummarizer())
        let services = mac.services
        // Only locked: an open demo's sidebar would lose the keyboard on every file it opens.
        services.demo = DemoWindows(showsImageHandle: scene == .editing, focusesEditor: isLocked)
        // Underlined place names would mark every capture.
        services.settings.update { $0.checksSpelling = false }
        do {
            try DemoSeed.seed(scene, into: services)
        } catch {
            fatalError("Couldn't seed the demo workspace: \(error)")
        }
        return mac
    }

    @MainActor
    func applyAppearance() {
        NSApp.appearance = theme.flatMap(NSAppearance.init(named:))
    }
}

/// What a demo window does beyond an ordinary one: while locked, it ignores the pointer, so a capture shows no hover
/// effect wherever the pointer rests, and a stray click lands on the window beneath rather than changing the scene.
struct DemoWindowConfigurator: NSViewRepresentable {
    let mode: DemoMode

    func makeNSView(context: Context) -> NSView {
        let view = DemoWindowAnchorView()
        view.isLocked = mode.isLocked
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DemoWindowAnchorView: NSView {
    var isLocked = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isLocked {
            window?.ignoresMouseEvents = true
        }
    }
}
#endif
