import MarkneatKit
import SwiftUI

/// Names a new iCloud workspace, or renames one.
struct WorkspaceNameSheet: View {
    let sheet: WorkspaceSheet
    let model: WorkspaceWindowModel
    @State private var name: String
    /// Why the last attempt failed, shown under the field rather than as an alert behind the sheet.
    @State private var failure: String?
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    init(sheet: WorkspaceSheet, model: WorkspaceWindowModel) {
        self.sheet = sheet
        self.model = model
        switch sheet {
        case .newICloudWorkspace:
            _name = State(initialValue: "")
        case .renameICloudWorkspace(let id):
            _name = State(initialValue: model.iCloudWorkspaces.first { $0.id == id }?.name ?? "")
        }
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
        switch sheet {
        case .newICloudWorkspace:
            "New iCloud Workspace"
        case .renameICloudWorkspace:
            "Rename iCloud Workspace"
        }
    }

    private var actionTitle: String {
        switch sheet {
        case .newICloudWorkspace:
            "Create"
        case .renameICloudWorkspace:
            "Rename"
        }
    }

    private func submit() {
        failure = switch sheet {
        case .newICloudWorkspace:
            model.createICloudWorkspace(named: name)
        case .renameICloudWorkspace(let id):
            model.renameICloudWorkspace(id, to: name)
        }
        if failure == nil {
            dismiss()
        }
    }
}
