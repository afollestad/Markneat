import MarkneatAppCore
import SwiftUI

/// Sets the account's notes password, changes it, or replaces a forgotten one.
struct NotesPasswordSheet: View {
    @State private var form: NotesPasswordModel
    @FocusState private var typing: NotesPasswordModel.Field?
    @Environment(\.dismiss) private var dismiss

    init(form: NotesPasswordModel) {
        _form = State(initialValue: form)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            if let notice = form.notice {
                Text(notice)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                fields
            }
        }
        .padding(AppMetrics.paneInset)
        .fittedSheet(width: 400)
        .interactiveDismissDisabled(form.isSaving)
        .onAppear { typing = firstField }
    }

    @ViewBuilder private var fields: some View {
        Text(explanation)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 8) {
            if form.purpose == .change {
                SecureField("Current password", text: $form.current)
                    .focused($typing, equals: .current)
                SecureField("New password", text: $form.password)
                    .focused($typing, equals: .password)
            } else {
                SecureField("Password", text: $form.password)
                    .focused($typing, equals: .password)
            }
            SecureField("Repeat password", text: $form.confirmation)
                .focused($typing, equals: .confirmation)
            TextField("Hint (optional)", text: $form.hint)
                .focused($typing, equals: .hint)
        }
        .textFieldStyle(.roundedBorder)
        // Never disabled while it saves: that takes the keyboard for good, though a wrong password is to be typed again.
        .onSubmit(submit)
        if let failure = form.failure {
            Text(failure)
                .font(.callout)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        if form.purpose != .change {
            Toggle("Also open notes with \(form.deviceCheck.phrase)", isOn: $form.opensWithDevice)
        }
        ViewThatFits(in: .horizontal) {
            HStack {
                progress
                Spacer()
                answers
            }
            VStack(alignment: .trailing, spacing: 12) {
                progress
                answers
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder private var progress: some View {
        if form.isSaving {
            ProgressView()
                .controlSize(.small)
        }
    }

    @ViewBuilder private var answers: some View {
        Button("Cancel", role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
            .disabled(form.isSaving)
        Button(action, action: save)
            .keyboardShortcut(.defaultAction)
            .disabled(!form.canSave)
    }

    private var title: String {
        switch form.purpose {
        case .set: "Set a Notes Password"
        case .change: "Change Your Notes Password"
        case .reset: "Replace a Forgotten Password"
        }
    }

    private var explanation: String {
        switch form.purpose {
        case .set:
            "One password opens all your locked notes, on all your devices. Nobody can recover it: if you forget it, your "
                + "locked notes stay locked."
        case .change:
            "Your locked notes are locked again under the new password. People you share them with need it too."
        case .reset:
            form.carriesNotesOver
                ? "You'll confirm with \(form.deviceCheck.phrase), so the new password also opens the notes you've already locked."
                : "The new password is for notes you lock from now on. Notes already locked still need the old one, "
                + "unless they're unlocked now."
        }
    }

    private var action: String {
        form.purpose == .change ? "Change Password" : "Set Password"
    }

    private var firstField: NotesPasswordModel.Field {
        form.purpose == .change ? .current : .password
    }

    /// Return goes on to what's still to fill in, as on an iPhone it otherwise puts the keyboard away.
    private func submit() {
        if form.canSave {
            save()
        } else if !form.isSaving {
            typing = form.purpose == .change && form.current.isEmpty ? .current : form.password.isEmpty ? .password : .confirmation
        }
    }

    private func save() {
        Task {
            if await form.save(reason: PlatformWords.replacePasswordReason) {
                dismiss()
            } else if let field = form.failedField {
                typing = field
            }
        }
    }
}
