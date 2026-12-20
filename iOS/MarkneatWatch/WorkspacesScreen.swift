import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The iCloud workspaces, to switch to, rename, or add to. Deleting one isn't offered: it goes from every device.
struct WorkspacesScreen: View {
    let browsing: WorkspaceBrowsing
    let shown: WorkspaceRef
    @State private var naming: Naming?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(browsing.workspaces) { workspace in
                Button {
                    browsing.open(workspace)
                    dismiss()
                } label: {
                    HStack {
                        Text(workspace.name)
                        Spacer(minLength: 0)
                        if shown == .internal(workspace.id) {
                            Image(systemName: "checkmark")
                                .accessibilityLabel("Shown")
                        }
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button("Rename", systemImage: "pencil") { naming = .rename(workspace) }
                }
            }
            Button("New Workspace", systemImage: "plus") { naming = .create }
        }
        .navigationTitle("Workspaces")
        .sheet(item: $naming) { naming in
            switch naming {
            case .create:
                NameSheet(title: "New Workspace", name: "") { browsing.create(named: $0).map(SheetResult.refused) ?? .done }
            case .rename(let workspace):
                NameSheet(title: "Rename", name: workspace.name) { browsing.rename(workspace.id, to: $0).map(SheetResult.refused) ?? .done }
            }
        }
    }

    enum Naming: Identifiable {
        case create
        case rename(InternalWorkspace)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let workspace): workspace.id.rawValue
            }
        }
    }
}
