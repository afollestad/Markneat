import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// What stands over a locked note until its password, or the device's check, opens it.
struct LockedNoteGate: View {
    let session: DocumentSession
    let model: WorkspaceWindowModel
    @State private var unlocking: NotesUnlockModel
    @State private var height: CGFloat = 0
    /// Waits for what's over the gate to close.
    @State private var uncovering: Task<Void, Never>?
    @FocusState private var isTyping: Bool

    init(session: DocumentSession, model: WorkspaceWindowModel) {
        self.session = session
        self.model = model
        _unlocking = State(initialValue: model.notesUnlock())
    }

    var body: some View {
        // Over an iPhone's keyboard, large text may leave no room for all of it. Never `ViewThatFits`, whose other
        // choice is another field: the keyboard would close as it opened.
        ScrollView {
            EmptyState(systemImage: "lock", title: "This Note Is Locked", message: unlocking.prompt, size: .pane) {
                VStack(spacing: 10) {
                    NotesUnlockField(unlocking: unlocking) { unlock() }
                        .focused($isTyping)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 260)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { buttons }
                        VStack(spacing: 10) { buttons }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .onPlaceChange(
            in: model.hostWindow,
            isHidden: model.hidesEditor || model.services.notes.isLeft,
            departures: model.services.notes.departures
        ) { place, isFirst in
            // Locked while it was read, as by Lock Notes Now, it mustn't ask to open again at once.
            moved(to: place, quietly: isFirst && session.lockedInSight)
        }
        .onDisappear { uncovering?.cancel() }
    }

    private var note: URL {
        session.url
    }

    @ViewBuilder private var buttons: some View {
        if unlocking.opensWithDevice {
            DeviceUnlockButton(unlocking: unlocking, note: note) {}
        }
        Button("Unlock") { unlock() }
            .disabled(!unlocking.canUnlock)
    }

    private func moved(to place: NotesUnlockModel.Place, quietly: Bool) {
        uncovering?.cancel()
        guard place == .inFront, let window = model.hostWindow, window.showsSheet else {
            tell(place, quietly: quietly)
            return
        }
        tell(.behind, quietly: quietly)
        uncovering = Task { [system = model.editor.system] in
            if await system.sheetsClose(in: window) {
                tell(.inFront, quietly: quietly)
            }
        }
    }

    /// In a task of its own, never `uncovering`: Face ID moves the gate behind, which would cancel it.
    private func tell(_ place: NotesUnlockModel.Place, quietly: Bool) {
        Task { await unlocking.gate(over: note, at: place, quietly: quietly, reason: PlatformWords.unlockReason) }
    }

    private func unlock() {
        Task {
            if await !unlocking.unlock(note) {
                isTyping = true
            }
        }
    }
}

/// Asks for the notes password before a command that needs it.
struct NotesUnlockSheet: View {
    let request: NotesUnlockRequest
    let model: WorkspaceWindowModel
    @State private var unlocking: NotesUnlockModel
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    init(request: NotesUnlockRequest, model: WorkspaceWindowModel) {
        self.request = request
        self.model = model
        _unlocking = State(initialValue: model.notesUnlock(for: request))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.note.map { "“\($0.lastPathComponent)” Is Locked" } ?? "Your Notes Are Locked")
                .font(.headline)
            Text(request.reason + (request.note == nil ? "" : " " + unlocking.prompt))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            NotesUnlockField(unlocking: unlocking) { unlock() }
                .focused($isTyping)
            ViewThatFits(in: .horizontal) {
                HStack {
                    deviceButton
                    Spacer()
                    answers
                }
                VStack(alignment: .leading, spacing: 12) {
                    deviceButton
                    HStack {
                        Spacer()
                        answers
                    }
                }
            }
            if let skip = request.skip {
                Button(skip) { model.skipUnlocking() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(AppMetrics.paneInset)
        .fittedSheet(width: 400)
        .onAppear { isTyping = true }
    }

    @ViewBuilder private var deviceButton: some View {
        if unlocking.opensWithDevice {
            DeviceUnlockButton(unlocking: unlocking, note: request.note) { dismiss() }
        }
    }

    @ViewBuilder private var answers: some View {
        Button("Cancel", role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
        Button("Unlock") { unlock() }
            .keyboardShortcut(.defaultAction)
            .disabled(!unlocking.canUnlock)
    }

    private func unlock() {
        Task {
            if await unlocking.unlock(request.note) {
                dismiss()
            } else {
                isTyping = true
            }
        }
    }
}

/// The password, with why the last one didn't open the note, and then its hint. What holds it gives it back the keyboard
/// after a wrong one: Return takes it away on iOS.
private struct NotesUnlockField: View {
    @Bindable var unlocking: NotesUnlockModel
    let submit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SecureField("Password", text: $unlocking.password)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            if let failure = unlocking.failure {
                Text(failure)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                if let hint = unlocking.hint {
                    Text("Hint: \(hint)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if unlocking.couldOpenWithDevice {
                Toggle("Use \(unlocking.deviceCheck.actionTitle) next time", isOn: $unlocking.keepsForDevice)
                    .checkboxToggleStyle()
            }
        }
    }
}

private struct DeviceUnlockButton: View {
    let unlocking: NotesUnlockModel
    let note: URL?
    let opened: () -> Void

    var body: some View {
        Button {
            Task {
                if await unlocking.unlockWithDevice(note, reason: PlatformWords.unlockReason) {
                    opened()
                }
            }
        } label: {
            Label("Use \(unlocking.deviceCheck.actionTitle)", systemImage: unlocking.deviceCheck.symbolName)
        }
        .disabled(unlocking.isUnlocking)
    }
}
