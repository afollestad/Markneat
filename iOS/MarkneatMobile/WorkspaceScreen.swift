import MarkneatKit
import MarkneatUI
import SwiftUI

/// A workspace's files beside the open one.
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
        // Not the model's `columnVisibility`, which the Mac keeps: dismissing an iPad's portrait overlay would save the
        // sidebar hidden for every launch after.
        NavigationSplitView {
            WorkspaceSidebar(model: model)
        } detail: {
            DocumentStandIn(model: model)
        }
        .modifier(WorkspacePresentations(model: model))
        .onAppear { model.activate() }
        .onDisappear { Task { await model.deactivate() } }
    }
}

/// Where the editor goes, once iOS has one; until then, the open file's title over nothing.
private struct DocumentStandIn: View {
    let model: WorkspaceWindowModel

    var body: some View {
        Group {
            if model.document == nil {
                EmptyState(systemImage: "doc.text", title: "No File Open", message: "Choose a file, or make a new one.", size: .pane) {
                    Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
                        .disabled(model.root == nil)
                }
            } else {
                Color.clear
            }
        }
        .navigationTitle(model.document == nil ? "" : model.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
