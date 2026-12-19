import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// `MobileSystem.chooseWorkspace`'s question.
struct SharedNoteWorkspaceSheet: View {
    let question: SharedNoteWorkspaceQuestion
    let workspaces: [InternalWorkspace]
    @State var chosen: WorkspaceID
    let answer: (WorkspaceID?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Workspace", selection: $chosen) {
                        ForEach(workspaces) { workspace in
                            Text(workspace.name).tag(workspace.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(question.message)
                        .font(.headline)
                        .foregroundStyle(Color.primary)
                        .textCase(nil)
                } footer: {
                    Text(question.detail)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { choose(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(question.confirm) { choose(chosen) }
                }
            }
        }
    }

    private func choose(_ workspace: WorkspaceID?) {
        answer(workspace)
        dismiss()
    }
}
