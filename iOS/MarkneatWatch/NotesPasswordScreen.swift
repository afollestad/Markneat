import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// Settings ▸ Notes Password: the account's password, and how this watch unlocks and locks what's under it.
struct NotesPasswordScreen: View {
    let notes: NotesLockService
    @State private var form: NotesPasswordModel?

    var body: some View {
        List {
            Section {
                if notes.hasPassword {
                    Button("Change Password") { form = NotesPasswordModel(.change, notes: notes) }
                    Button("Forgot Password") { form = NotesPasswordModel(.reset, notes: notes) }
                } else {
                    Button("Set Password") { form = NotesPasswordModel(.set, notes: notes) }
                }
                if notes.holdsKeys {
                    Button("Lock Notes Now", systemImage: "lock") { Task { await notes.relock() } }
                }
            }
            Section {
                Toggle(
                    "Open Notes with Passcode",
                    isOn: Binding(get: { notes.keepsForDevice }, set: { opens in Task { await notes.setOpensWithDevice(opens) } })
                )
            } footer: {
                if notes.keepsForDevice, notes.isUnlocked, !notes.opensWithDevice {
                    Text("Markneat can't use this watch's passcode, or it has none, so your notes need the password each time.")
                } else {
                    Text("Once you've typed the password on this watch.")
                }
            }
            Section {
                Picker("Lock Notes After", selection: Binding(get: { notes.timeout }, set: { notes.setTimeout($0) })) {
                    ForEach(NotesTimeout.whereLeavingLocks, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Counted from when you last used them. They also lock as soon as you lower your wrist or leave Markneat.")
            }
        }
        .navigationTitle("Notes Password")
        .sheet(item: $form) { form in
            NavigationStack {
                NotesPasswordForm(form: form) { self.form = nil }
            }
        }
    }
}

/// Sets the notes password, changes it, or replaces a forgotten one.
struct NotesPasswordForm: View {
    @State private var form: NotesPasswordModel
    private let skip: NotesUnlockForm.Skip?
    private let done: () -> Void

    init(form: @autoclosure @escaping () -> NotesPasswordModel, skip: NotesUnlockForm.Skip? = nil, done: @escaping () -> Void) {
        _form = State(initialValue: form())
        self.skip = skip
        self.done = done
    }

    var body: some View {
        List {
            if let notice = form.notice {
                Text(notice)
                    .font(.footnote)
                Button("Done", action: done)
            } else {
                fields
            }
        }
        .navigationTitle(title)
        .interactiveDismissDisabled(form.isSaving)
    }

    @ViewBuilder private var fields: some View {
        Text(form.explanation(confirmingWith: "your watch passcode"))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .listRowBackground(Color.clear)
        Group {
            if form.purpose == .change {
                SecureField("Current Password", text: $form.current)
            }
            SecureField(form.purpose == .set ? "Password" : "New Password", text: $form.password)
            SecureField("Repeat Password", text: $form.confirmation)
            TextField("Hint (Optional)", text: $form.hint)
            if form.purpose != .change {
                Toggle("Also Open with Passcode", isOn: $form.opensWithDevice)
            }
        }
        .disabled(form.isSaving)
        if let warning = form.warning {
            Text(warning)
                .font(.footnote)
        }
        if let failure = form.failure {
            Text(failure)
                .font(.footnote)
                .foregroundStyle(.red)
        }
        if form.isSaving {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else {
            Button(form.action, action: save)
                .disabled(!form.canSave)
            if let skip {
                Button(skip.title, action: skip.act)
            }
        }
    }

    private var title: String {
        switch form.purpose {
        case .set: "Set Password"
        case .change: "Change"
        case .reset: "Replace"
        }
    }

    private func save() {
        Task {
            if await form.save(reason: "Replace your notes password.") {
                done()
            } else if let said = form.failure ?? form.notice {
                AccessibilityNotification.Announcement(said).post()
            }
        }
    }
}
