import AppKit
import MarkneatAppCore
import MarkneatEditor

/// Locks the notes again as the Mac sleeps, its screen locks, or another person's session takes over, and counts the
/// person's input as using them, which the lock service's timeout runs from.
@MainActor
final class NotesRelocking {
    /// macOS names the screen's lock nowhere public; without it, a locked screen's display sleeping still counts.
    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")

    private let notes: NotesLockService
    private var monitor: Any?

    /// Tests stand their own center in for the workspace's, and leave out the Mac's, which every app hears.
    init(
        notes: NotesLockService,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        mac: DistributedNotificationCenter? = .default()
    ) {
        self.notes = notes
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification
        ] {
            workspace.addObserver(self, selector: #selector(relock), name: name, object: nil)
        }
        // Held back until the app is active again otherwise.
        mac?.addObserver(
            self, selector: #selector(relock), name: Self.screenLocked, object: nil, suspensionBehavior: .deliverImmediately
        )
        monitor = LocalEventMonitors.add(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [notes] _ in
            notes.noteActivity()
            return false
        }
    }

    @objc private func relock() {
        Task { await notes.relock() }
    }
}
