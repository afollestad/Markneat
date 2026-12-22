import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// What stands over a locked note until its password, or the device's check, opens it.
struct LockedNoteGate: View {
    let note: URL
    @State private var unlocking: NotesUnlockModel

    init(note: URL, model: WorkspaceWindowModel) {
        self.note = note
        _unlocking = State(initialValue: model.notesUnlock())
    }

    var body: some View {
        EmptyState(systemImage: "lock", title: "This Note Is Locked", message: unlocking.prompt, size: .pane) {
            VStack(spacing: 10) {
                NotesUnlockField(unlocking: unlocking) { unlock() }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 260)
                HStack(spacing: 8) {
                    if unlocking.opensWithDevice {
                        DeviceUnlockButton(unlocking: unlocking, note: note) {}
                    }
                    Button("Unlock") { unlock() }
                        .disabled(!unlocking.canUnlock)
                }
            }
        }
    }

    private func unlock() {
        Task { _ = await unlocking.unlock(note) }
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
            HStack {
                if unlocking.opensWithDevice {
                    DeviceUnlockButton(unlocking: unlocking, note: request.note) { dismiss() }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Unlock") { unlock() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!unlocking.canUnlock)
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

    private func unlock() {
        Task {
            if await unlocking.unlock(request.note) {
                dismiss()
            }
        }
    }
}

/// The password, with why the last one didn't open the note, and then its hint.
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
            Label("Use \(unlocking.deviceCheck.title)", systemImage: unlocking.deviceCheck.symbolName)
        }
        .disabled(unlocking.isUnlocking)
    }
}
