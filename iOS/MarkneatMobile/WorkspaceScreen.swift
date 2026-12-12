import MarkneatKit
import MarkneatUI
import SwiftUI

/// A workspace's files.
struct WorkspaceScreen: View {
    @State private var model: WorkspaceWindowModel

    init(workspace: WorkspaceRef, services: AppServices) {
        _model = State(initialValue: WorkspaceWindowModel(workspace: workspace, services: services))
    }

    /// A screen over a model already made, as tests render one.
    init(model: WorkspaceWindowModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            List {
                FolderRows(folder: "", depth: 0, model: model)
            }
            .overlay { SidebarEmptyStates(model: model) }
            .navigationTitle(model.name)
        }
        .onAppear { model.activate() }
        .onDisappear { Task { await model.deactivate() } }
    }
}

/// A folder's rows, each open folder followed by its own.
private struct FolderRows: View {
    let folder: String
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.children(of: folder)) { node in
            let isExpanded = node.isExpandable && model.isExpanded(node.relativePath)
            HStack {
                if node.isExpandable {
                    SidebarFolderToggle(isExpanded: isExpanded) {
                        model.setExpanded(!isExpanded, folder: node.relativePath)
                    }
                }
                Text(node.name)
                    .lineLimit(1)
            }
            .padding(.leading, CGFloat(depth) * 16)
            if isExpanded {
                FolderRows(folder: node.relativePath, depth: depth + 1, model: model)
            }
        }
    }
}
