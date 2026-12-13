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
        .background {
            WindowReader { [model] window in model.attach(window) }
        }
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

/// Hands over the window it's shown in, as it's put in one.
private struct WindowReader: UIViewRepresentable {
    let found: (UIWindow) -> Void

    func makeUIView(context: Context) -> ReaderView {
        ReaderView(found: found)
    }

    func updateUIView(_ view: ReaderView, context: Context) {}

    final class ReaderView: UIView {
        private let found: (UIWindow) -> Void

        init(found: @escaping (UIWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("Not decoded")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window {
                found(window)
            }
        }
    }
}
