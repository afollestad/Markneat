import MarkneatKit
import SwiftUI

/// Names a new iCloud workspace, or renames one.
struct WorkspaceNameSheet: View {
    /// The workspace renamed; `nil` names a new one.
    let renaming: WorkspaceID?
    let model: WorkspaceWindowModel
    @State private var name: String
    /// Why the last attempt failed, shown under the field rather than as an alert behind the sheet.
    @State private var failure: String?
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    init(renaming: WorkspaceID?, model: WorkspaceWindowModel) {
        self.renaming = renaming
        self.model = model
        _name = State(initialValue: model.iCloudWorkspaces.first { $0.id == renaming }?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            Text(["iCloud workspaces live inside Markneat.", PlatformWords.workspaceWindows].compactMap(\.self).joined(separator: " "))
                .font(.callout)
                .foregroundStyle(.secondary)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isNaming)
                .onSubmit(submit)
            if let failure {
                Text(failure)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(AppMetrics.paneInset)
        .fittedSheet()
        // An iPhone's sheet raises no keyboard by itself.
        .onAppear { isNaming = true }
    }

    private var title: String {
        renaming == nil ? "New iCloud Workspace" : "Rename iCloud Workspace"
    }

    private var actionTitle: String {
        renaming == nil ? "Create" : "Rename"
    }

    private func submit() {
        failure = if let renaming {
            model.renameICloudWorkspace(renaming, to: name)
        } else {
            model.createICloudWorkspace(named: name)
        }
        if failure == nil {
            dismiss()
        }
    }
}
