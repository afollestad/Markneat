import AppKit
import MarkneatEditor
import MarkneatKit
import Observation
import SwiftUI

/// One workspace window: its sidebar tree, what's selected, and the file open in it.
///
/// Paths are relative to the workspace's root, as `WorkspaceViewState` keeps them. The window shows one file at a time
/// and holds that file's session (`DocumentSessionRegistry`) under its own `owner`, so another window selecting the same
/// file is told this one has it. Views read this model and call its methods; it alone reaches the services.
@MainActor
@Observable
final class WorkspaceWindowModel {
    /// The workspace shown. A folder workspace whose folder moved since takes its new location as the window appears.
    private(set) var workspace: WorkspaceRef
    let owner = SessionOwner()
    /// The folder shown, `nil` when a folder workspace's folder can't be found.
    private(set) var root: URL?
    private(set) var tree: FileTree?
    /// Set when the root couldn't be listed, as when macOS hasn't given Markneat access to it.
    private(set) var rootUnreadable = false
    var expandedFolders: Set<String> = []
    /// The sidebar's selection: a file, a folder, or nothing.
    var selectedPath: String?
    /// The file open in the editor, which a folder selection leaves in place.
    var openFile: String?
    var document: OpenDocument?
    /// The row being renamed in place, and a count that starts each rename's field afresh.
    var renaming: String?
    var renameSession = 0
    var sheet: WorkspaceSheet?
    var confirmation: WorkspaceConfirmation?
    var error: WorkspaceError?
    var columnVisibility = NavigationSplitViewVisibility.all {
        didSet { services.workspaceState.update(workspace) { $0.showsSidebar = columnVisibility != .detailOnly } }
    }
    /// Whether the window shows files as their Markdown source rather than rendered (View ▸ Show Source, ⌘/). Switch it
    /// with an open file only through `toggleSource()`, which lands both modes' typing and compositions, takes the
    /// keyboard from the view going, and carries the place over.
    var showsSource = false {
        didSet {
            services.workspaceState.update(workspace) { $0.showsSource = showsSource }
            document?.needsText = showsSource
        }
    }

    /// Whether the outline inspector shows beside the file (View ▸ Show Outline, ⌥⌘I).
    var showsOutline = false {
        didSet { services.workspaceState.update(workspace) { $0.showsOutline = showsOutline } }
    }
    /// The workspace's Markdown files and folders, for Quick Open, search, and Move To, crawled once the sidebar first
    /// lists (`loadFileIndex()`).
    var fileIndex: WorkspaceFileIndex?
    /// Whether Quick Open shows, and what's typed in it.
    var showsQuickOpen = false
    var quickOpenQuery = "" {
        didSet {
            if quickOpenQuery != oldValue {
                quickOpenSubmitted = nil
            }
        }
    }
    /// The files Quick Open lists, ranked off the main actor (`rankQuickOpen()`), and what they were ranked from, which
    /// lags what's typed and the files while a ranking is under way; `nil` before the first since Quick Open showed with
    /// anything changed.
    var quickOpenResults: [QuickOpenResult] = []
    var quickOpenRankedKey: QuickOpenKey?
    /// What the sidebar's search field holds; results replace the files while it holds something.
    var searchQuery = "" {
        didSet {
            if searchQuery != oldValue {
                searchQueryChanged()
            }
        }
    }
    /// Each file's matches for `searchQuery`, as they stream in, and whether more may come.
    var searchResults: [WorkspaceSearchResult] = []
    var isSearching = false
    /// Set by Find in Workspace… until the sidebar's search field takes the keyboard, which the sidebar may show only
    /// later (it was hidden).
    var wantsSearchFocus = false
    /// Asks the sidebar's list for the keyboard, once: the sidebar clears it as it answers, giving the list the keyboard
    /// only where `SidebarListFocus` and the list showing allow. Set by a Quick Open pick that shows a file another window
    /// has, as when the file is picked there, and by another window's drop of this list's item, whose undo is here.
    var wantsListFocus: SidebarListFocus?
    /// Whether Quick Open closed by handing the keyboard on (a pick, Find in Workspace…) rather than back: it mustn't
    /// go back to the file being left, where typing meant for the next would land unseen.
    @ObservationIgnored var quickOpenHandsOnKeyboard = false
    /// What had the keyboard as Quick Open took it, which gets it back when Quick Open closes or its pick opens nothing,
    /// and, for a text field, where its caret was.
    @ObservationIgnored weak var keyboardBeforeQuickOpen: NSResponder?
    @ObservationIgnored var keyboardFieldSelection: NSRange?
    /// The file a Quick Open pick is opening, until it's open, has opened nothing, or another switch is asked for.
    @ObservationIgnored var quickOpenPick: String?
    /// The pick that the question about discarding edits that won't save stands in the way of, and what the keyboard
    /// went back to as the question showed (`closeDocument(switchingTo:)`), which the pick's file takes it from if
    /// they're discarded (`discardUnsavedEdits(then:)`).
    @ObservationIgnored var quickOpenPickAsked: String?
    @ObservationIgnored weak var keyboardForPick: NSResponder?
    /// How many times `editorTheme(accent:)` has built the rendered view's theme, which tests count.
    @ObservationIgnored var editorThemeBuilds = 0
    /// How far a print or PDF has got laying itself out, once it has taken long enough to show (`printProgressDelay`).
    var exportProgress: Double? {
        didSet {
            showsExportProgress = exportProgress != nil
            shownExportProgress = exportProgress ?? shownExportProgress
        }
    }
    /// Whether the print's progress sheet shows, which the window's root reads instead of `exportProgress`: reading that
    /// would redraw the whole window at every step, as each block measured takes one.
    private(set) var showsExportProgress = false
    /// How far the latest print or PDF got, which its sheet keeps showing as it slides away once it's laid out.
    private(set) var shownExportProgress = 0.0
    /// How far a print or PDF has got laying itself out, shown or not yet.
    @ObservationIgnored var printPrepared: Double?
    /// Images coming into the open file, once they've taken long enough to show (`importingImages(_:)`).
    var imageImport: ImageImportProgress? {
        didSet { shownImageImport = imageImport ?? shownImageImport }
    }
    /// The latest images shown coming in, which their sheet keeps showing as it slides away once they're in.
    private(set) var shownImageImport: ImageImportProgress?
    /// Every image import under way, shown or not yet, oldest first, and those that have taken long enough to show.
    @ObservationIgnored var imageImports: [ImageImportProgress] = []
    @ObservationIgnored var dueImageImports: Set<ObjectIdentifier> = []
    /// The import, export, or sidebar move or copy (`itemTransfer`) under way, which the window's progress sheet shows.
    var folderTransfer: FolderTransferProgress? {
        didSet {
            showsFolderTransfer = folderTransfer != nil
            shownFolderTransfer = folderTransfer ?? shownFolderTransfer
        }
    }
    /// Whether a folder transfer is under way, which the window's root (its sheet) and the menus (Import and Export)
    /// read instead of `folderTransfer`, whose progress would redraw them at every step.
    private(set) var showsFolderTransfer = false
    /// The latest folder transfer, which its sheet keeps showing as it slides away once the transfer's over.
    private(set) var shownFolderTransfer: FolderTransferProgress?
    /// Where the open file's editor has the window's keyboard (`keyboardMoved()`), or `nil` while something else has it:
    /// the sidebar, Quick Open, a link's card.
    private(set) var keyboard: DocumentKeyboard?

    /// The crawl and index updates under way, in order, each after the one before, and a count telling stale ones apart.
    @ObservationIgnored var indexingChain: [Task<Void, Never>] = []
    @ObservationIgnored var indexGeneration = 0
    @ObservationIgnored var folderDestinationCache: FolderDestinationCache?
    @ObservationIgnored var searching: Task<Void, Never>?
    /// Counts clicks on search matches, so only the latest selects its match (`openSearchMatch(_:in:)`).
    @ObservationIgnored var searchMatchOpenings = 0
    /// Counts clicks on outline headings, so only the latest takes source mode's caret (`jump(to:)`).
    @ObservationIgnored var outlineJumps = 0
    /// The print or PDF under way (`isPrinting`), from asking where a PDF goes until the print panel closes.
    var exporting: Task<Void, Never>?
    @ObservationIgnored var folderTransferTask: Task<Void, Never>?
    @ObservationIgnored var itemTransfer: ItemTransfer?
    /// The file operation or undo under way, which the next one waits for (`serially`).
    @ObservationIgnored var transferring: Task<Void, Never>?
    /// Auto-naming's link follows waiting their turn (`autoName`), which a later name of the same file joins.
    var waitingNameFollows: [NameFollow] = []
    /// The one under way, whose file isn't named again until it's done: its listing would miss both names.
    @ObservationIgnored var runningNameFollow: NameFollow?
    /// The last one's findings for the next (`NameFollowHistory`), and the operations begun, telling them stale.
    @ObservationIgnored var lastNameFollow: NameFollowHistory?
    @ObservationIgnored var operationsBegun = OperationsBegun()
    /// The undo manager tests hand in, as there's no window (`fileUndoManager`).
    @ObservationIgnored var undoManagerOverride: UndoManager?
    /// The file steps on the undo manager, or under way, for taking them off (`dropAllFileUndo`).
    @ObservationIgnored var fileUndoSteps = NSHashTable<FileUndoStep>.weakObjects()
    /// How many file steps went on the undo manager (`FileUndoStep.registeredAt`).
    @ObservationIgnored var fileUndoCount = 0
    /// The undo or redo last started (`runFileUndo`), which tests wait for.
    @ObservationIgnored var lastFileUndo: Task<Void, Never>?
    /// Follows what Quick Open ranks while it shows (`rankQuickOpen()`), and how many rankings it has made, which tests
    /// count.
    @ObservationIgnored var quickOpenRanker: Task<Void, Never>?
    @ObservationIgnored var quickOpenRankings = 0
    /// The query Return was pressed on before its results were ranked, whose best match opens once they are.
    @ObservationIgnored var quickOpenSubmitted: String?

    /// The mode the latest ⌘/ asked for while a switch waits on source mode's commit, or on the rendered view's edits
    /// being written out, so a second press undoes the first rather than repeating it.
    @ObservationIgnored var requestedShowsSource: Bool?
    /// Follows the window's first responder (`followKeyboard(in:)`).
    @ObservationIgnored private var keyboardObservation: NSKeyValueObservation?
    @ObservationIgnored private weak var keyboardWindow: NSWindow?

    @ObservationIgnored let services: AppServices
    @ObservationIgnored private var monitor: (any WorkspaceChangeMonitor)?
    @ObservationIgnored var autoNameTimer: Task<Void, Never>?
    /// Set while a drag out of the sidebar carries the open note (`SidebarDragController.handOff()`): naming it after
    /// its first line then would leave the drag carrying a path that's gone, so `autoName()` waits, however its timer
    /// comes round.
    @ObservationIgnored var holdsNaming = false
    @ObservationIgnored var isActive = false
    /// The open file's real path as FSEvents reports it, to tell its changes from others'.
    @ObservationIgnored var openFileRealPath: String?
    /// The file switch under way, which the next one waits for, and a count that lets only the latest go ahead.
    @ObservationIgnored var switching: Task<Void, Never>?
    @ObservationIgnored var switchGeneration = 0
    /// How many switches are asked for and not yet done: while any is, the file open is the one being left.
    @ObservationIgnored var switchesUnderway = 0
    /// Paths Markneat is renaming or moving itself right now, so the session's move notice, which can arrive first, isn't
    /// taken for a rename someone made in Finder, nor a path missing mid-move for a file gone (`checkMarkedFiles()`).
    @ObservationIgnored var renamingFrom: Set<String> = []
    /// Each folder's visible rows, kept until the tree or Show All Files changes.
    @ObservationIgnored private var childrenCache: [String: CachedRows] = [:]
    @ObservationIgnored private var treeRevision = 0

    init(workspace: WorkspaceRef, services: AppServices) {
        self.workspace = workspace
        self.services = services
    }

    var name: String {
        services.name(of: workspace)
    }

    /// The window's title: the open file's name, or the workspace's.
    var title: String {
        openFile.map { ($0 as NSString).lastPathComponent } ?? name
    }

    var openFileURL: URL? {
        guard let root, let openFile else {
            return nil
        }
        return WorkspacePaths.url(of: openFile, in: root)
    }

    // MARK: - Keyboard

    /// Where the window's keyboard is, as the open file's commands see it.
    enum DocumentKeyboard: Equatable {
        /// The rendered view's text: its blocks or its canvas.
        case rendered
        case source
        /// Either view's find bar.
        case findBar
    }

    /// Whether the rendered view has the keyboard, so Format, Insert, and its Edit items (`MarkdownEditorActions`)
    /// reach it. Off anywhere else, where their shortcuts belong to what has the keyboard, or beep, rather than doing
    /// nothing.
    var takesEditorCommands: Bool {
        keyboard == .rendered && !showsSource
    }

    /// The window `keyboard` follows, as it's recorded (`attach(_:)`).
    func followKeyboard(in window: NSWindow) {
        guard keyboardWindow !== window else {
            return
        }
        keyboardWindow = window
        keyboardObservation = window.observe(\.firstResponder) { [weak self] _, _ in
            Task { @MainActor in
                self?.keyboardMoved()
            }
        }
        keyboardMoved()
    }

    /// Reads where the keyboard is afresh. Each block's view takes the keyboard in turn as the caret crosses them, so the
    /// value changes, and what shows it updates, only as it leaves the file's text or comes back.
    func keyboardMoved() {
        let rendered = document?.renderedEditor.keyboard
        let source = document?.editor.keyboard
        let place: DocumentKeyboard? = if rendered == .text {
            .rendered
        } else if source == .text {
            .source
        } else if rendered == .findBar || source == .findBar {
            .findBar
        } else {
            nil
        }
        if place != keyboard {
            keyboard = place
        }
    }

    // MARK: - Lifecycle

    /// Called as the window appears: records it, starts watching the folder, lists the sidebar, and opens the file the
    /// router asked for or the one open last time. Returns the loading, for tests to wait on.
    @discardableResult
    func activate() -> Task<Void, Never>? {
        guard !isActive else {
            return nil
        }
        isActive = true
        followMovedFolder()
        services.windows.register(self)
        services.restoreSet.windowOpened(workspace)
        services.recents.noteOpened(workspace)
        if case .internal(let id) = workspace {
            services.workspaces.markUsed(id)
        }
        let state = services.workspaceState.state(for: workspace)
        expandedFolders = state.expandedFolders
        columnVisibility = state.showsSidebar ? .all : .detailOnly
        showsSource = state.showsSource
        showsOutline = state.showsOutline
        let file = services.router.takePendingSelection(for: workspace) ?? state.selectedFile
        return startShowingRoot(selecting: file)
    }

    /// Called as the window closes: lets any file switch finish, saves the open file, and lets it go. Edits that won't
    /// save stay with the app, which asks about them (`AppLifecycle`).
    func deactivate() async {
        guard isActive else {
            return
        }
        isActive = false
        // Its file operations' steps go with it: the window that undoes them is closing.
        dropAllFileUndo()
        monitor?.stop()
        monitor = nil
        autoNameTimer?.cancel()
        searching?.cancel()
        // Stops its ranking, and drops a Return still waiting for its results.
        closeQuickOpen()
        exporting?.cancel()
        await stopFolderTransfer()
        await stopImageImports()
        // A move under way finishes, its links rewritten, before the window lets go; ones queued behind it see the
        // window inactive and don't start.
        await transferring?.value
        forgetFileIndex()
        services.restoreSet.windowClosed(workspace)
        services.windows.unregister(self)
        await switching?.value
        guard let document else {
            return
        }
        self.document = nil
        guard let session = document.session else {
            document.stop()
            return
        }
        await document.finishEditing()
        autoNameTimer?.cancel()
        if await releaseClosing(session) {
            services.windows.sessionReleased(at: session.url)
        } else {
            services.sessions.transfer(session, from: owner, to: services.appOwner)
            services.onOrphanedEdits?(session)
        }
    }

    /// The workspace's folder moved, as an iCloud workspace's does when renamed: shows it from its new place, where the
    /// files inside keep their paths, so a search keeps its query.
    func rootMoved() {
        guard isActive else {
            return
        }
        startShowingRoot(selecting: nil, keepingSearch: true)
        if let url = document?.session?.url {
            openFileRealPath = FileTreeLister.realPath(of: url)
        }
    }

    /// Lists the root, watches it, and reveals `file`. Unless `keepingSearch` (the same folder, moved), the search field
    /// empties: results found under another folder name paths that may not be there.
    @discardableResult
    private func startShowingRoot(selecting file: String?, keepingSearch: Bool = false) -> Task<Void, Never>? {
        monitor?.stop()
        monitor = nil
        forgetFileIndex()
        if !keepingSearch {
            searchQuery = ""
        }
        root = services.root(of: workspace)
        guard let root else {
            tree = nil
            treeRevision += 1
            return nil
        }
        tree = FileTree(root: root)
        treeRevision += 1
        monitor = services.monitorFactory(root) { [weak self] events in
            self?.filesChanged(events)
        }
        // Files gone while no window watched.
        checkMarkedFiles()
        // A search kept searches again in the new place, its index crawled straight away.
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
        return Task {
            await loadTree()
            // After the sidebar's first listing, which the crawl would only slow.
            if isActive {
                loadFileIndex()
            }
            if let file {
                await reveal(file).value
            }
        }
    }

    /// A folder workspace whose folder moved since it was last open takes its new location, and what this Mac
    /// remembers about it moves along.
    private func followMovedFolder() {
        guard case .folder(let location) = workspace, let resolved = location.resolved(), resolved.path != location.path else {
            return
        }
        let moved = WorkspaceRef.folder(resolved)
        services.workspaceState.workspaceMoved(from: workspace, to: moved)
        services.restoreSet.workspaceMoved(from: workspace, to: moved)
        services.recents.remove(location)
        workspace = moved
    }

    // MARK: - Tree

    /// `folder`'s rows, filtered by Show All Files.
    func children(of folder: String) -> [FileTreeNode] {
        // Both observable inputs are read before the cache, so a view reading rows still updates when either changes.
        let showsAllFiles = services.settings.settings.showsAllFiles
        guard var tree else {
            return []
        }
        if let cached = childrenCache[folder], cached.revision == treeRevision, cached.showsAllFiles == showsAllFiles {
            return cached.rows
        }
        tree.showsAllFiles = showsAllFiles
        let rows = tree.children(of: folder) ?? []
        childrenCache[folder] = CachedRows(revision: treeRevision, showsAllFiles: showsAllFiles, rows: rows)
        return rows
    }

    /// Changes the tree, which every cached row list depends on.
    private func updateTree(_ change: (inout FileTree) -> Void) {
        guard var tree else {
            return
        }
        change(&tree)
        self.tree = tree
        treeRevision += 1
    }

    func node(at path: String) -> FileTreeNode? {
        tree?.children(of: WorkspacePaths.parent(of: path))?.first { $0.relativePath == path }
    }

    /// Lists `folder` off the main actor, unless its parent isn't listed yet.
    func load(_ folder: String) async {
        guard let request = tree?.request(for: folder) else {
            return
        }
        do {
            let listing = try await FileTreeLister.listInBackground(request)
            updateTree { $0.insert(listing) }
            if folder.isEmpty {
                rootUnreadable = false
            }
        } catch {
            updateTree { $0.unload(folder) }
            if folder.isEmpty {
                rootUnreadable = true
            }
        }
    }

    func filesChanged(_ events: [WorkspaceFileEvent]) {
        updateFileIndex(for: events)
        if events.contains(where: { !$0.flags.isDisjoint(with: [.removed, .renamed, .mustRescan, .rootChanged]) }) {
            checkMarkedFiles()
        }
        if let tree {
            for folder in tree.foldersAffected(by: events) {
                Task { await load(folder) }
            }
        }
        if let openFileRealPath, events.contains(where: { $0.path == openFileRealPath }), let session = document?.session {
            // Writers that skip file coordination never reach the presenter.
            Task { await session.checkDisk() }
        }
    }
}

/// How the sidebar's list asks for the keyboard (`WorkspaceWindowModel.wantsListFocus`).
enum SidebarListFocus: Equatable {
    /// Only if nothing has it, as a Quick Open pick's file would take it.
    case ifFree
    /// From whatever has it but a rename's field or Quick Open, as the list's own drop takes it, so Edit ▸ Undo reaches
    /// the step a drop registered.
    case always
}

/// A folder's visible rows, and what they were shaped from.
private struct CachedRows {
    let revision: Int
    let showsAllFiles: Bool
    let rows: [FileTreeNode]
}
