import UIKit

/// Counts the person's touches, scrolls, keys and VoiceOver in a window as using the notes, which the lock service's timeout
/// runs from, and takes none of them. A pan, since UIKit offers a trackpad's or mouse's scrolls to no plain recognizer.
final class NotesActivity: UIPanGestureRecognizer {
    private let used: () -> Void

    private init(_ used: @escaping () -> Void) {
        self.used = used
        super.init(target: nil, action: nil)
        allowedScrollTypesMask = .all
        // VoiceOver keeps its gestures from the app.
        NotificationCenter.default.addObserver(
            self, selector: #selector(elementFocused), name: UIAccessibility.elementFocusedNotification, object: nil
        )
    }

    /// In place of the last one: a window outlives the workspaces an iPhone shows in it.
    static func follow(in window: UIWindow, _ used: @escaping () -> Void) {
        followers(in: window).forEach(window.removeGestureRecognizer)
        window.addGestureRecognizer(NotesActivity(used))
    }

    /// Counts what only a view hears of, such as VoiceOver reading on inside one element.
    static func count(in window: UIWindow?) {
        window.map(followers)?.forEach { $0.used() }
    }

    private static func followers(in window: UIWindow) -> [NotesActivity] {
        window.gestureRecognizers?.compactMap { $0 as? NotesActivity } ?? []
    }

    @objc private func elementFocused() {
        // One replaced may not be freed yet.
        if view != nil {
            used()
        }
    }

    override func shouldReceive(_ event: UIEvent) -> Bool {
        used()
        return false
    }
}
