import MarkneatEditorCore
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
            DocumentDetail(model: model)
        }
        .modifier(WorkspacePresentations(model: model))
        .focusedSceneValue(\.workspaceWindow, model)
        .background {
            WindowReader { [model] window in model.attach(window) }
        }
        .onAppear { model.activate() }
        .onDisappear { Task { await model.deactivate() } }
    }
}

/// The open file, in the rendered or source editor.
private struct DocumentDetail: View {
    let model: WorkspaceWindowModel
    /// A compact width has the formatting over the keyboard instead (`KeyboardBar`).
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        FilePane(model: model) { session, document in
            SourcePane(session: session, document: document, model: model)
        } rendered: { session, document in
            RenderedPane(session: session, document: document, model: model) { inputs in
                MarkdownEditorView(inputs) { KeyboardBar(model: model) }
            }
        }
        .navigationTitle(model.document == nil ? "" : model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let document = model.document, document.session != nil {
                if sizeClass == .regular {
                    FormattingToolbar(model: model, route: .responderChain)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(MenuCommand.find.title, systemImage: "magnifyingglass") {
                        let source = (document.editor.host as? SourceTextView)?.findInteraction
                        let rendered = (document.renderedEditor.engine?.host as? BlockListUIView)?.findInteraction
                        (model.showsSource ? source : rendered)?.presentFindNavigator(showingReplace: false)
                    }
                    Button(
                        (model.showsSource ? MenuCommand.toggleSource.alternateTitle : nil) ?? MenuCommand.toggleSource.title,
                        systemImage: model.showsSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
                    ) {
                        Task { await model.toggleSource() }
                    }
                }
            }
        }
    }
}

private struct SourcePane: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        SourceEditorView(
            controller: document.editor,
            isEditable: session.isEditable,
            imageDirectory: session.url.deletingLastPathComponent(),
            fontSize: model.editorSettings.textSize,
            checksSpelling: model.editorSettings.checksSpelling,
            theme: SourceTheme(accent: accent),
            makeKeyboardBar: { KeyboardBar(model: model) }
        )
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
