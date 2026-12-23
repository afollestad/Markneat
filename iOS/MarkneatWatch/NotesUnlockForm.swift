import MarkneatAppCore
import SwiftUI

/// Asks for a notes password, or the watch's passcode once it stands in for it: over a locked note, or before what needs
/// one. It goes as what it stands in for sees the notes unlocked.
struct NotesUnlockForm: View {
    /// A way on without unlocking.
    struct Skip {
        let title: String
        let act: () -> Void
    }

    let title: String
    let reason: String?
    /// `nil` for the account's notes alone.
    let note: URL?
    let skip: Skip?
    @State private var unlocking: NotesUnlockModel

    init(title: String, reason: String? = nil, note: URL?, skip: Skip? = nil, unlocking: @autoclosure @escaping () -> NotesUnlockModel) {
        self.title = title
        self.reason = reason
        self.note = note
        self.skip = skip
        _unlocking = State(initialValue: unlocking())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                LockedNotice(title: title, detail: detail)
                // Above the field: below, it's off the screen that the text input closes onto.
                if let failure = unlocking.failure {
                    UnlockFailure(failure: failure, hint: unlocking.hint)
                }
                if unlocking.opensWithDevice {
                    Button("Use Passcode", systemImage: "key") {
                        attempt { await unlocking.unlockWithDevice(note, reason: "Open your locked notes.") }
                    }
                }
                // Above too: the field unlocks as its text input closes.
                if unlocking.couldOpenWithDevice {
                    Toggle("Use Passcode next time", isOn: $unlocking.keepsForDevice)
                        .font(.footnote)
                }
                SecureField("Password", text: $unlocking.password)
                    .onSubmit { attempt { await unlocking.unlock(note) } }
                if unlocking.isUnlocking {
                    ProgressView()
                } else {
                    Button("Unlock") { attempt { await unlocking.unlock(note) } }
                        .disabled(!unlocking.canUnlock)
                }
                if let skip {
                    Button(skip.title, action: skip.act)
                }
            }
            .disabled(unlocking.isUnlocking)
            .scenePadding(.horizontal)
        }
    }

    private var detail: String {
        guard let reason else {
            return unlocking.prompt
        }
        return note == nil ? reason : reason + " " + unlocking.prompt
    }

    private func attempt(_ unlock: @escaping () async -> Bool) {
        Task {
            if await !unlock(), let failure = unlocking.failure {
                AccessibilityNotification.Announcement(failure).post()
            }
        }
    }
}

struct LockedNotice: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "lock")
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

struct UnlockFailure: View {
    let failure: String
    let hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(failure)
                .foregroundStyle(.red)
            if let hint {
                Text("Hint: \(hint)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Stands over a locked note, on its screen or in a sheet that shows its text.
struct NoteGate: View {
    let browser: WorkspaceBrowser
    let note: NoteEditor

    var body: some View {
        NotesUnlockForm(title: "This Note Is Locked", note: note.url, unlocking: browser.notesUnlock(for: note.path))
    }
}

/// Asks to unlock the account's notes, or to set their first password, before what needs its key.
struct OwnNotesGate: View {
    let notes: NotesLockService
    let reason: String
    var skip: NotesUnlockForm.Skip?

    var body: some View {
        if notes.hasPassword {
            NotesUnlockForm(title: "Your Notes Are Locked", reason: reason, note: nil, skip: skip, unlocking: NotesUnlockModel(notes: notes))
        } else {
            NotesPasswordForm(form: NotesPasswordModel(.set, notes: notes), skip: skip) {}
        }
    }
}

extension NoteEditor {
    /// Whether the note's text may not show. Not only once it's locked: with the wrist down, the watch can go on showing
    /// the last thing drawn before it suspended the app.
    func isHidden(in phase: ScenePhase) -> Bool {
        isLocked || isProtected && phase != .active
    }
}

extension View {
    /// Hides this under `gate` while `isShut`. It stays there: the watch's text input, open over it, hands what's typed to
    /// its field only while the field is around.
    func shut(_ isShut: Bool, @ViewBuilder by gate: () -> some View) -> some View {
        ZStack {
            opacity(isShut ? 0 : 1)
                .allowsHitTesting(!isShut)
                .accessibilityHidden(isShut)
            if isShut {
                gate()
            }
        }
    }
}
