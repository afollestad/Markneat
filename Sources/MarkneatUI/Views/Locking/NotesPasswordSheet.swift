import MarkneatAppCore
import SwiftUI

/// Sets the account's notes password, changes it, or replaces a forgotten one.
struct NotesPasswordSheet: View {
    @State private var form: NotesPasswordModel
    @FocusState private var typing: NotesPasswordModel.Field?
    @State private var hasTypedPassword = false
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
        .onChange(of: typing) { left, _ in
            if left == .password, !form.password.isEmpty {
                hasTypedPassword = true
            }
        }
    }

    @ViewBuilder private var fields: some View {
        Text(form.explanation(confirmingWith: form.deviceCheck.phrase))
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
            warning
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

    /// Above the field typed in next: any lower, and at a large text size an iPhone's keyboard hides it.
    @ViewBuilder private var warning: some View {
        // Every password starts out easy to guess, so not while it's first typed.
        if let warning = form.warning, hasTypedPassword || !form.confirmation.isEmpty {
            Label {
                Text(warning)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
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
        Button(form.action, action: save)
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
