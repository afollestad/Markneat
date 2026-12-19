#if DEBUG
import AppKit
import MarkneatAppCore
import MarkneatEditor
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The Mac's side of a `DemoLaunch`, which `scripts/desktop/run.sh --demo` and `scripts/desktop/screenshots.sh` start in
/// a copy of the debug app.
struct DemoMode {
    /// The window's size, in points; the screenshots are this at 2×. `demo_window_size` in `scripts/lib/demo.sh` too.
    static let windowSize = CGSize(width: 1280, height: 800)

    let launch: DemoLaunch

    /// `nil` for an ordinary launch.
    static let current = DemoLaunch.current.map(DemoMode.init)

    /// The app's services over freshly wiped demo storage, seeded with the scene.
    @MainActor
    func makeServices(profile: AppStorageProfile = .demo(), system: any MacSystem = LiveSystem()) -> MacServices {
        // Locked, the window ignores the pointer, and `LocalEventMonitors` drops every key press. (SwiftUI runs its own
        // `NSApplication` subclass and ignores `NSPrincipalClass`, so dropping keys in `sendEvent(_:)` isn't an option.)
        if launch.isLocked {
            LocalEventMonitors.lock()
        }
        // The first-launch question would cover the window, and isn't the developer's to answer for a demo.
        profile.preferences.set(true, forKey: DefaultAppPrompt.askedKey)
        // Captures show excerpts, the same on every Mac, and never wait on the model.
        let mac = MacServices(profile: profile, system: system, summarizer: UnavailableSummarizer())
        launch.prepare(mac.services)
        return mac
    }
}

/// What a demo window does beyond an ordinary one: while locked, it ignores the pointer, so a capture shows no hover
/// effect wherever the pointer rests, and a stray click lands on the window beneath rather than changing the scene.
struct DemoWindowConfigurator: NSViewRepresentable {
    let mode: DemoMode

    func makeNSView(context: Context) -> NSView {
        let view = DemoWindowAnchorView()
        view.isLocked = mode.launch.isLocked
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
