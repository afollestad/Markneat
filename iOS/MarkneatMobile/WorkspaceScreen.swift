import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A workspace's files beside the open one.
struct WorkspaceScreen: View {
    @State private var model: WorkspaceWindowModel
    /// Not the model's `columnVisibility`, which the Mac keeps: dismissing an iPad's portrait overlay would save the
    /// sidebar hidden for every launch after. Set as the screen is made: a split ignores a change as it appears.
    @State private var columns: NavigationSplitViewVisibility
    /// The column a collapsed split shows: the editor whenever a note is picked, not only from the files' list.
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    /// Whether a picked note's editor waits for a transition over the split to end (`openEditor()`).
    @State private var isWaitingToOpen = false
    @State private var isSearchPresented = false
    /// Takes the keyboard back for a search already under way, which presenting again wouldn't.
    @FocusState private var isSearchFocused: Bool
    /// Find in Workspace's own trip back to the list, whose search field takes the keyboard.
    @State private var isGoingToSearch = false
    /// Not the sidebar's: a hidden sidebar leaves the window, taking ⌘,'s presenter and sheet with it.
    @State private var settings = SettingsPresenter()
    @State private var cover = NotesCover()
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(workspace: WorkspaceRef, services: AppServices, editor: EditorServices, onChange: @escaping (WorkspaceRef) -> Void) {
        let model = WorkspaceWindowModel(workspace: workspace, services: services, editor: editor)
        model.onWorkspaceChange = onChange
        self.init(model: model)
    }

    /// A screen over a model already made, as tests render one.
    init(model: WorkspaceWindowModel) {
        _model = State(initialValue: model)
        _columns = State(initialValue: model.services.router.showsFileOnly(model.workspace) ? .detailOnly : .all)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            WorkspaceSidebar(
                model: model, selection: listSelection, settings: settings, isSearchPresented: $isSearchPresented,
                isSearchFocused: $isSearchFocused
            )
        } detail: {
            DocumentDetail(model: model) { note in
                if note != nil {
                    openEditor()
                }
            }
        }
        .modifier(WorkspacePresentations(model: model))
        .sheet(isPresented: $settings.isShown) {
            SettingsSheet(model: model.services.settingsWindow, opening: settings.page)
        }
        .modifier(QuickOpenOverlay(model: model, top: 8))
        .onChange(of: model.wantsSearchFocus, initial: true) { showSearch() }
        // Not alone: a list that pushes the editor first, as at launch, can keep this from hearing of it. The split would go
        // on as if the list showed, and an alert over the editor push it again without its title.
        .onChange(of: model.selectedNote, initial: true) { _, note in
            if note != nil {
                openEditor()
            }
        }
        .onChange(of: sizeClass) { _, size in
            // Going back cleared the selection a widened window's list should show for the file still open.
            if size == .regular, model.selectedPath == nil {
                model.selectedPath = model.openFile
            }
        }
        .onChange(of: sizeClass == .compact && compactColumn == .sidebar, initial: true) { _, hides in
            model.hidesEditor = hides
        }
        .onChange(of: compactColumn) { _, column in
            // Going back, as the files' list does on its own. The editor gone from view lets go of the keyboard, which
            // would otherwise type into it unseen.
            if column == .sidebar, sizeClass == .compact {
                model.select(nil)
                if !isGoingToSearch {
                    model.hostWindow?.dropKeyboard()
                }
            }
            isGoingToSearch = false
        }
        .focusedSceneValue(\.workspaceWindow, model)
        .focusedSceneValue(\.settingsPresenter, settings)
        .background {
            WindowReader { [model, cover] window in
                model.attach(window)
                NotesActivity.follow(in: window) { [notes = model.services.notes] in notes.noteActivity() }
                cover.follow(window) { [weak model] in model?.showsUnlockedNote == true }
            }
        }
        .onAppear { model.activate() }
        .onDisappear {
            cover.stop()
            Task { await model.deactivate() }
        }
    }

    /// The files' list's selection, which opens the editor in a collapsed split as `compactColumn` does. Its getter reads
    /// live state, never a copy handed down: the list can read it before it's given a new one.
    private var listSelection: Binding<String?> {
        Binding { isWaitingToOpen || windowInTransition != nil ? nil : model.selectedNote } set: { model.select($0) }
    }

    /// The window, while a sheet, question, or alert opens or closes over a collapsed split's list. An editor opened then
    /// loses its title for the rest of the launch, and starts its text as if below a large one.
    private var windowInTransition: UIWindow? {
        guard sizeClass == .compact, compactColumn == .sidebar, let window = model.hostWindow,
              MobileSystem.topController(in: window)?.transitionCoordinator != nil else {
            return nil
        }
        return window
    }

    private func openEditor() {
        guard !isWaitingToOpen else {
            return
        }
        guard let window = windowInTransition else {
            compactColumn = .detail
            return
        }
        isWaitingToOpen = true
        Task {
            await MobileSystem.transitionsEnd(in: window)
            isWaitingToOpen = false
            if model.selectedNote != nil {
                compactColumn = .detail
            }
        }
    }

    /// Find in Workspace shows the sidebar's search field, with the keyboard.
    private func showSearch() {
        guard model.wantsSearchFocus else {
            return
        }
        model.wantsSearchFocus = false
        if sizeClass == .compact {
            isGoingToSearch = compactColumn != .sidebar
            compactColumn = .sidebar
        } else if columns == .detailOnly {
            columns = .all
        }
        isSearchPresented = true
        isSearchFocused = true
    }
}

/// The outline: an inspector beside the editor on a regular width, and a sheet over it on a compact one. Never an
/// inspector in a collapsed split: a note opened other than by a tap in the list then shows under the list's bars, with
/// no way back.
private struct OutlinePresentation: ViewModifier {
    @Bindable var model: WorkspaceWindowModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        if sizeClass == .regular {
            content.inspector(isPresented: $model.showsOutline) { outline(closesOnJump: false) }
        } else {
            content.sheet(isPresented: $model.showsOutline) {
                outline(closesOnJump: true)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func outline(closesOnJump: Bool) -> some View {
        OutlinePane(model: model) { headings, jump in
            OutlineTable(headings: headings) { heading in
                if closesOnJump {
                    model.showsOutline = false
                }
                jump(heading)
            }
        }
    }
}

/// The open file, in the rendered or source editor.
private struct DocumentDetail: View {
    @Bindable var model: WorkspaceWindowModel
    let noteSelected: (String?) -> Void
    /// A compact width has the formatting over the keyboard instead (`KeyboardBar`).
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0

    var body: some View {
        FilePane(model: model) { session, document in
            SourcePane(session: session, document: document, model: model)
        } rendered: { session, document in
            RenderedPane(session: session, document: document, model: model) { inputs in
                MarkdownEditorView(inputs) { KeyboardBar(model: model) }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: model.selectedNote, initial: true) { _, note in noteSelected(note) }
        .navigationTitle(model.document == nil ? "" : model.title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(SteadyNavigationBar())
        .modifier(OutlinePresentation(model: model))
        .toolbarRole(.editor)
        .toolbar {
            if model.document?.session != nil, sizeClass == .regular {
                // Gives way first as the editor narrows; the actions after it would otherwise be cut off.
                FormattingToolbar(model: model, route: .responderChain, placement: .secondaryAction)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                // Also with no file open, or an iPad's outline would have no way to close.
                if model.document?.session != nil || model.showsOutline {
                    Button(
                        (model.showsOutline ? MenuCommand.toggleOutline.alternateTitle : nil) ?? MenuCommand.toggleOutline.title,
                        systemImage: "list.bullet.indent"
                    ) {
                        model.toggleOutline()
                    }
                }
                if let document = model.document, document.session != nil {
                    if sizeClass == .regular, width < 600 {
                        // Beside the formatting, four buttons leave no room for the title in an 11-inch iPad's portrait split
                        // (about 510 pt); the bar drops the title before it folds anything away.
                        Menu("More", systemImage: "ellipsis") { viewActions(document, inMenu: true) }
                    } else {
                        viewActions(document, inMenu: false)
                    }
                    // Last, so the share sheet's popover points at the bar's trailing end (`SharingSheet.make`).
                    Button("Share", systemImage: "square.and.arrow.up") {
                        Task { await model.shareOpenFile() }
                    }
                    .disabled(model.isPreparingShare)
                    .modifier(AnchoredQuestion(.shareButton, model: model))
                }
            }
        }
    }

    @ViewBuilder
    private func viewActions(_ document: OpenDocument, inMenu: Bool) -> some View {
        Button(MenuCommand.find.title, systemImage: "magnifyingglass") {
            model.findInteraction?.presentFindNavigator(showingReplace: false)
        }
        .disabled(document.session?.isShut == true)
        if inMenu {
            // An iOS menu checks a toggle, beside a title that already names what a press does.
            Button(SourceToggle.title(isOn: model.showsSource), systemImage: SourceToggle.symbol) {
                Task { await model.toggleSource() }
            }
        } else {
            SourceToggle(isOn: model.showsSource) {
                Task { await model.toggleSource() }
            }
        }
    }
}

/// Keeps the bar at its full height: an open iPhone Duo's shrinks as the text scrolls. The editors end at the bar, so that
/// resizes the one scrolling, which moves the bar again, leaving it half hidden or hanging the source view.
private struct SteadyNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        // Some builds of 27.0 lack the symbol, and crash; the Duo came with 27.1.
        if #available(iOS 27.1, *) {
            content.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            content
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
            allowsWritingTools: !session.isProtected,
            imageDirectory: model.isFileAlone ? nil : session.url.deletingLastPathComponent(),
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
