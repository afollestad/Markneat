import AppKit
import MarkneatAppCore
import MarkneatEditor

/// Locks the notes again as the Mac sleeps, its screen locks, or another person's session takes over, and counts the
/// person's input as using them, which the lock service's timeout runs from. VoiceOver keeps its keys from the app, so the
/// editors tell of its reading (`EditorController.onVoiceOverRead`).
@MainActor
final class NotesRelocking {
    /// macOS names the screen's lock nowhere public; without it, a locked screen's display sleeping still counts.
    private static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    private static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    private let notes: NotesLockService
    private let isSessionAway: () -> Bool
    private var monitor: Any?

    /// Tests stand their own centers in for the workspace's and the app's, and leave out the Mac's, which every app hears.
    init(
        notes: NotesLockService,
        workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
        mac: DistributedNotificationCenter? = .default(),
        app: NotificationCenter = .default,
        isSessionAway: @escaping () -> Bool = { NotesRelocking.sessionIsAway }
    ) {
        self.notes = notes
        self.isSessionAway = isSessionAway
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification
        ] {
            workspace.addObserver(self, selector: #selector(relock), name: name, object: nil)
        }
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification
        ] {
            workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        app.addObserver(self, selector: #selector(activate), name: NSApplication.didBecomeActiveNotification, object: nil)
        // The Mac's are held back until the app is active again otherwise.
        mac?.addObserver(self, selector: #selector(comeBack), name: Self.screenUnlocked, object: nil, suspensionBehavior: .deliverImmediately)
        app.addObserver(self, selector: #selector(resign), name: NSApplication.didResignActiveNotification, object: nil)
        mac?.addObserver(
            self, selector: #selector(relock), name: Self.screenLocked, object: nil, suspensionBehavior: .deliverImmediately
        )
        monitor = LocalEventMonitors.add(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [notes] _ in
            notes.noteActivity()
            if notes.isLeft {
                notes.isLeft = false
            }
            return false
        }
    }

    @objc private func relock() {
        notes.isLeft = true
        Task { await notes.relock() }
    }

    @objc private func activate() {
        notes.isActive = true
    }

    @objc private func resign() {
        notes.isActive = false
        Task { await notes.appResigned() }
    }

    /// Awake, the Mac may still ask for its password, or show another person's session.
    @objc private func wake() {
        if !isSessionAway() {
            comeBack()
        }
    }

    @objc private func comeBack() {
        notes.isLeft = false
    }

    private nonisolated static var sessionIsAway: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true || session?[kCGSessionOnConsoleKey as String] as? Bool == false
    }
}
