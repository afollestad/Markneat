import MarkneatAppCore
import MarkneatEditorCore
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
package final class WorkspaceWindowModel {
    /// The workspace shown: only ever the same one, from where it is now or by a newer bookmark.
    package internal(set) var workspace: WorkspaceRef {
        didSet { onWorkspaceChange?(workspace) }
    }
    /// Told of every change to `workspace`, a new bookmark included, which leaves it equal.
    @ObservationIgnored package var onWorkspaceChange: ((WorkspaceRef) -> Void)?
    package let owner = SessionOwner()
    /// The folder shown, or around a file opened alone, out of reach (`reachesFolder`); `nil` when either can't be found.
    package private(set) var root: URL?
    package private(set) var tree: FileTree?
    /// Set when the root couldn't be listed, as when macOS hasn't given Markneat access to it.
    package private(set) var rootUnreadable = false
    var expandedFolders: Set<String> = []
    /// `WorkspaceViewState.pinnedFiles`, copied as the tree changes (`refreshPinnedPaths()`), so a pin that moved with
    /// its note never names a path the tree doesn't list yet, which would show it in its old folder meanwhile.
    package internal(set) var pinnedPaths: Set<String> = []
    package var selectedPath: String?
    /// The file open in the editor, which a folder selection leaves in place.
    package var openFile: String?
    package var document: OpenDocument?
    /// The row being renamed in place, and a count that starts each rename's field afresh.
    package var renaming: String? {
        // Told again: SwiftUI can draw a new row as this changes, by the value before, and that row would never hear of it.
        didSet { withMutation(keyPath: \.renaming) {} }
    }
    package var renameSession = 0
    package var sheet: WorkspaceSheet?
    package var confirmation: WorkspaceConfirmation?
    @ObservationIgnored let notesPrompt = NotesPrompt()
    /// The alert that's up; `show(_:)` sets it.
    package var error: WorkspaceError?
    @ObservationIgnored let errors = WindowErrors()
    package var columnVisibility = NavigationSplitViewVisibility.all {
        didSet { services.workspaceState.update(workspace) { $0.showsSidebar = columnVisibility != .detailOnly } }
    }
    /// Whether the window shows files as their Markdown source rather than rendered (View ▸ Show Source, ⌘/). Switch it
    /// with an open file only through `toggleSource()`, which lands both modes' typing and carries the place over.
    package var showsSource = false {
        didSet {
            services.workspaceState.update(workspace) { $0.showsSource = showsSource }
            document?.needsText = showsSource
        }
    }

    /// Whether the outline inspector shows beside the file (View ▸ Show Outline, ⌥⌘I).
    package var showsOutline = false {
        didSet { services.workspaceState.update(workspace) { $0.showsOutline = showsOutline } }
    }
    /// The workspace's Markdown files and folders, crawled once the sidebar first lists (`loadFileIndex()`).
    var fileIndex: WorkspaceFileIndex? {
        get { fileIndexQueue.index }
        set { fileIndexQueue.index = newValue }
    }
    @ObservationIgnored let fileIndexQueue = FileIndexQueue()
    /// The tags of the workspace's files, for their rows (`WorkspaceWindowModel+Tags.swift`).
    package var tagIndex: WorkspaceTagIndex?
    package var showsQuickOpen = false
    /// Here rather than in its button, for the sidebar's hover popover, which mustn't open beside it.
    package var showsTagPicker = false
    /// The note whose tags the sidebar's Tags… shows (`WorkspaceWindowModel+SidebarTags.swift`).
    package var tagEditorPath: String? { didSet { if tagEditorPath != oldValue { tagEditorError = nil } } }
    /// Why Tags…' last change failed, shown in it: on iOS, the window's alert would wait behind its sheet.
    package var tagEditorError: String?
    /// Whether the open note's editor is out of sight: at compact width, while the list shows.
    package var hidesEditor = false
    /// On iOS, how many sidebar rows an item has on screen: two for a moment as pinning moves it.
    @ObservationIgnored package var rowsOnScreen: [String: Int] = [:]
    package var quickOpenQuery = "" { didSet { if quickOpenQuery != oldValue { quickOpenSubmitted = nil } } }
    /// The files Quick Open lists, ranked off the main actor (`rankQuickOpen()`), and what they were ranked from, which
    /// lags what's typed and the files while a ranking is under way; `nil` before the first since Quick Open showed with
    /// anything changed.
    package var quickOpenResults: [QuickOpenResult] = []
    var quickOpenRankedKey: QuickOpenKey?
    /// What the sidebar's search field holds; results replace the files while it holds something.
    package var searchQuery = "" {
        didSet {
            if searchQuery != oldValue {
                searchQueryChanged()
            }
        }
    }
    /// The tags the sidebar lists only notes carrying all of, in place of the files (`WorkspaceWindowModel+TagFilter.swift`).
    package var tagFilters: [String] = [] {
        didSet { if tagFilters != oldValue { tagFiltersChanged() } }
    }
    /// Each file's matches for `searchQuery`, as they stream in, and whether more may come.
    package var searchResults: [WorkspaceSearchResult] = []
    package var isSearching = false
    /// Asks the sidebar's search field for the keyboard, once: the sidebar clears it as it answers.
    package var wantsSearchFocus = false
    /// Asks the sidebar's list for the keyboard, once: the sidebar clears it as it answers, giving the list the keyboard
    /// only where `SidebarListFocus` and the list showing allow.
    package var wantsListFocus: SidebarListFocus?
    /// Whether Quick Open closed by handing the keyboard on (a pick, Find in Workspace…) rather than back: it mustn't
    /// go back to the file being left, where typing meant for the next would land unseen.
    @ObservationIgnored var quickOpenHandsOnKeyboard = false
    /// What had the keyboard as Quick Open took it, which gets it back when Quick Open closes or its pick opens nothing,
    /// and, for a text field, where its caret was.
    @ObservationIgnored weak var keyboardBeforeQuickOpen: PlatformResponder?
    @ObservationIgnored var keyboardFieldSelection: NSRange?
    /// The file a Quick Open pick is opening, until it's open, has opened nothing, or another switch is asked for.
    @ObservationIgnored var quickOpenPick: String?
    /// The pick that the question about discarding edits that won't save stands in the way of, and what the keyboard
    /// went back to as the question showed (`closeDocument(switchingTo:)`), which the pick's file takes it from if
    /// they're discarded (`discardUnsavedEdits(then:)`).
    @ObservationIgnored var quickOpenPickAsked: String?
    @ObservationIgnored weak var keyboardForPick: PlatformResponder?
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
    package private(set) var showsExportProgress = false
    /// How far the latest print or PDF got, which its sheet keeps showing as it slides away once it's laid out.
    package private(set) var shownExportProgress = 0.0
    /// How far a print or PDF has got laying itself out, shown or not yet.
    @ObservationIgnored var printPrepared: Double?
    /// Images coming into the open file, once they've taken long enough to show (`importingImages(_:)`).
    package var imageImport: ImageImportProgress? {
        didSet { shownImageImport = imageImport ?? shownImageImport }
    }
    /// The latest images shown coming in, kept for their sheet as `shownExportProgress` is.
    package private(set) var shownImageImport: ImageImportProgress?
    /// Every image import under way, shown or not yet, oldest first, and those that have taken long enough to show.
    @ObservationIgnored var imageImports: [ImageImportProgress] = []
    @ObservationIgnored var dueImageImports: Set<ObjectIdentifier> = []
    @ObservationIgnored var canvas: OpenCanvas?
    /// How many images didn't go in that the person is yet to read of (`imagesRefused(_:)`).
    var refusedImages = 0
    /// The import, export, or sidebar move or copy (`itemTransfer`) under way, which the window's progress sheet shows.
    package var folderTransfer: FolderTransferProgress? {
        didSet {
            showsFolderTransfer = folderTransfer != nil
            shownFolderTransfer = folderTransfer ?? shownFolderTransfer
            if folderTransfer == nil {
                coverClosed()
            }
        }
    }
    /// Whether a folder transfer is under way, read instead of `folderTransfer` as `showsExportProgress` is.
    package private(set) var showsFolderTransfer = false
    /// The latest folder transfer, kept for its sheet as `shownExportProgress` is.
    package private(set) var shownFolderTransfer: FolderTransferProgress?
    /// Where the open file's editor has the window's keyboard (`keyboardMoved()`), or `nil` while something else has it.
    package private(set) var keyboard: DocumentKeyboard?
    /// Whether anything in the window types with the keyboard, the open file's editor or not (a header input, the link
    /// card).
    package private(set) var keyboardIsTaken = false

    @ObservationIgnored var folderDestinationCache: FolderDestinationCache?
    @ObservationIgnored var searching: Task<Void, Never>?
    /// Counts clicks on search matches, so only the latest selects its match (`openSearchMatch(_:in:)`).
    @ObservationIgnored var searchMatchOpenings = 0
    /// Counts clicks on outline headings, so only the latest takes source mode's caret (`jump(to:)`).
    @ObservationIgnored var outlineJumps = 0
    /// The print or PDF under way (`isPrinting`), from asking where a PDF goes until the print panel closes.
    var exporting: Task<Void, Never>?
    /// Whether that's of a locked note, which another may have replaced in the window since.
    @ObservationIgnored var printsLockedNote = false
    package var isPreparingShare = false
    @ObservationIgnored var folderTransferTask: Task<Bool, Never>?
    @ObservationIgnored var itemTransfer: ItemTransfer?
    /// The file operation or undo under way, which the next one waits for (`serially`).
    @ObservationIgnored var transferring: Task<Void, Never>?
    /// The latest lock, observed as tests wait for it. Never in `transferring`, which a lock waits for: it would wait for itself.
    var locking: Task<Void, Never>?
    /// Auto-naming's link follows waiting their turn (`autoName`), which a later name of the same file joins.
    var waitingNameFollows: [NameFollow] = []
    /// The one under way, whose file isn't named again until it's done: its listing would miss both names.
    @ObservationIgnored var runningNameFollow: NameFollow?
    /// The last one's findings for the next (`NameFollowHistory`).
    @ObservationIgnored var lastNameFollow: NameFollowHistory?
    @ObservationIgnored var operationsBegun = OperationsBegun()
    /// The undo manager tests hand in (`fileUndoManager`).
    @ObservationIgnored var undoManagerOverride: UndoManager?
    /// The file steps on the undo manager, or under way, for taking them off (`dropAllFileUndo`).
    @ObservationIgnored var fileUndoSteps = NSHashTable<FileUndoStep>.weakObjects()
    /// How many file steps went on the undo manager (`FileUndoStep.registeredAt`).
    @ObservationIgnored var fileUndoCount = 0
    /// The undo or redo last started (`runFileUndo`), which tests wait for.
    @ObservationIgnored var lastFileUndo: Task<Void, Never>?
    /// Follows what Quick Open ranks while it shows (`rankQuickOpen()`), and its rankings so far, which tests count.
    @ObservationIgnored var quickOpenRanker: Task<Void, Never>?
    @ObservationIgnored var quickOpenRankings = 0
    /// The query Return was pressed on before its results were ranked, whose best match opens once they are.
    @ObservationIgnored var quickOpenSubmitted: String?

    /// The mode the latest ⌘/ asked for while a switch waits on source mode's commit, or on the rendered view's edits
    /// being written out, so a second press undoes the first rather than repeating it.
    @ObservationIgnored var requestedShowsSource: Bool?
    /// Follows the window's first responder (`followKeyboard(in:)`).
    @ObservationIgnored private var keyboardObservation: AnyObject?
    @ObservationIgnored private weak var keyboardWindow: PlatformWindow?

    @ObservationIgnored package let services: AppServices
    @ObservationIgnored package let editor: EditorServices
    @ObservationIgnored var monitor: (any WorkspaceChangeMonitor)?
    @ObservationIgnored var autoNameTimer: Task<Void, Never>?
    @ObservationIgnored var noteShowing: Task<Void, Never>?
    @ObservationIgnored var naming = OpenNoteNaming()
    @ObservationIgnored var isActive = false
    /// The open file's real path as FSEvents reports it, to tell its changes from others'.
    @ObservationIgnored var openFileRealPath: String?
    /// The file switch under way, which the next one waits for, and a count that lets only the latest go ahead.
    @ObservationIgnored var switching: Task<Void, Never>?
    @ObservationIgnored var switchGeneration = 0
    /// The root's listing, then what waits its turn behind it: the router's requests (`carryOut(_:)`), and a note the window
    /// before had (`previousWindowClosed()`).
    @ObservationIgnored var showing: Task<Void, Never>?
    /// Whether the last note waits for the window before to finish closing (`previousWindowClosed()`).
    @ObservationIgnored var reopensLastNote = false
    /// How many switches are asked for and not yet done: while any is, the file open is the one being left.
    @ObservationIgnored var switchesUnderway = 0
    /// Paths Markneat is renaming or moving itself right now, so the session's move notice, which can arrive first, isn't
    /// taken for a rename someone made in Finder, nor a path missing mid-move for a file gone (`checkMarkedFiles()`).
    @ObservationIgnored var renamingFrom: Set<String> = []
    /// The notes the tag filters list, kept until what they're shaped from changes (`filteredFiles()`).
    @ObservationIgnored var filteredFilesCache: FilteredFiles?
    /// The open note, listed under the tag filters while its tags are edited away (`filteredFiles()`).
    @ObservationIgnored var keptOpenFile: String?
    /// The workspace's access (`AppServices.open(_:)`), held while the window shows it.
    @ObservationIgnored var rootAccess: FolderAccess?
    /// Each folder's visible rows, kept until the tree, Show All Files, or the pins change.
    @ObservationIgnored private var childrenCache: [String: CachedRows] = [:]
    /// The Pinned section's rows, kept until the tree or the pins change (`pinnedFiles()`).
    @ObservationIgnored var pinnedFilesCache: PinnedFiles?
    @ObservationIgnored private(set) var treeRevision = 0

    package init(workspace: WorkspaceRef, services: AppServices, editor: EditorServices) {
        self.workspace = workspace
        self.services = services
        self.editor = editor
        fileIndexQueue.onIndex = { [weak self] in self?.tagIndex?.reconcile(with: $0) }
    }

    var openFileURL: URL? {
        guard let root, let openFile else {
            return nil
        }
        return WorkspacePaths.url(of: openFile, in: root)
    }

    // MARK: - Keyboard

    /// The window `keyboard` follows, as it's recorded (`attach(_:)`).
    func followKeyboard(in window: PlatformWindow) {
        guard keyboardWindow !== window else {
            return
        }
        keyboardWindow = window
        keyboardObservation = window.observeKeyboard { [weak self] in
            self?.keyboardMoved()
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
        // A find bar's field may sit outside the window, over the keyboard.
        let taken = place == .findBar || keyboardWindow?.keyboardTakesTyping == true
        if taken != keyboardIsTaken {
            keyboardIsTaken = taken
        }
    }

    // MARK: - Lifecycle

    /// Called as the window appears. Returns the loading, for tests to wait on.
    @discardableResult
    package func activate() -> Task<Void, Never>? {
        guard !isActive else {
            return nil
        }
        isActive = true
        let restored = workspace
        workspace = services.router.asOpened(workspace) ?? followedMove()
        services.windows.register(self)
        services.restoreSet.windowOpened(workspace)
        services.recents.noteOpened(workspace)
        if case .internal(let id) = workspace {
            services.workspaces.markUsed(id)
        }
        let state = services.workspaceState.state(for: workspace)
        expandedFolders = state.expandedFolders
        pinnedPaths = state.pinnedFiles
        showsSource = state.showsSource
        showsOutline = state.showsOutline
        tagFilters = state.tagFilters
        columnVisibility = state.showsSidebar && !services.router.showsFileOnly(workspace) ? .all : .detailOnly
        let request = services.router.takePendingRequest(for: restored) ?? services.router.takePendingRequest(for: workspace)
        let opensLastNote = request == nil || request == .newICloudWorkspace
        // One still closing has it.
        reopensLastNote = opensLastNote && !services.windows.closingModels(for: workspace).isEmpty
        startShowingRoot(selecting: opensLastNote && !reopensLastNote ? lastNote(in: state) : nil)
        return request.map(carryOut) ?? showing
    }

    /// Called as the window closes. Edits that won't save stay with the app, which asks about them (`AppLifecycle`).
    package func deactivate() async {
        guard isActive else {
            return
        }
        isActive = false
        services.windows.beginClosing(self)
        services.restoreSet.windowClosed(workspace)
        openFileShown()
        defer {
            rootAccess = nil // Once the open file is saved.
            services.windows.windowModel(for: workspace)?.previousWindowClosed()
        }
        // The window that undoes its file steps is closing.
        dropAllFileUndo()
        notesPrompt.close()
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
        tagIndex?.stop()
        await tagIndex?.flush()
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
        await services.letGo(session, by: owner, access: rootAccess)
        // The summaries outlive the window.
        releaseOpenFileTasks()
    }

    /// The workspace's folder moved, as an iCloud workspace's does when renamed: shows it from its new place, where the
    /// files inside keep their paths, so a search keeps its query.
    package func rootMoved() {
        guard isActive else {
            return
        }
        startShowingRoot(selecting: nil, keepingSearch: true)
        if let root, let openFile {
            document?.session?.restore(to: root.appendingPathComponent(openFile))
        }
        if let url = document?.session?.url {
            let oldRealPath = openFileRealPath
            openFileRealPath = FileTreeLister.realPath(of: url)
            openFileSummaryMoved(from: oldRealPath)
        }
    }

    /// Lists the root, watches it, and reveals `file`. Unless `keepingSearch` (the same folder, moved), the search field
    /// empties: results found under another folder name paths that may not be there.
    func startShowingRoot(selecting file: String?, keepingSearch: Bool = false) {
        monitor?.stop()
        monitor = nil
        forgetFileIndex()
        if !keepingSearch {
            searchQuery = ""
        }
        let opened = services.open(workspace)
        (root, rootAccess) = (opened?.url, opened?.access)
        let previousTags = replaceTagIndex()
        guard let root else {
            tree = nil
            treeRevision += 1
            Task { await previousTags?.flush() }
            return
        }
        tree = FileTree(root: root, onlyFile: fileAlone)
        treeRevision += 1
        // A file alone can't have its folder watched; its session hears of its changes.
        monitor = isFileAlone ? nil : services.monitor(root) { [weak self] events in
            self?.filesChanged(events)
        }
        // Files gone while no window watched.
        checkMarkedFiles()
        // A search kept searches again in the new place, its index crawled straight away.
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
        showing = Task { [tags = tagIndex] in
            // The index before keeps its tags in the same file; the rows show them from their first listing.
            await previousTags?.flush()
            await tags?.load()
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

    // MARK: - Tree

    /// `folder`'s rows, filtered by Show All Files, without the pinned notes the Pinned section lists instead.
    package func children(of folder: String) -> [FileTreeNode] {
        // Every observable input is read before the cache, so a view reading rows still updates when any changes.
        let showsAllFiles = services.settings.settings.showsAllFiles
        let pinned = pinnedPaths
        guard var tree else {
            return []
        }
        if let cached = childrenCache[folder], cached.revision == treeRevision, cached.showsAllFiles == showsAllFiles, cached.pinned == pinned {
            return cached.rows
        }
        tree.showsAllFiles = showsAllFiles
        let rows = (tree.children(of: folder) ?? []).filter { $0.kind != .markdown || !pinned.contains($0.relativePath) }
        childrenCache[folder] = CachedRows(revision: treeRevision, showsAllFiles: showsAllFiles, pinned: pinned, rows: rows)
        return rows
    }

    /// Changes the tree, which every cached row list depends on.
    func updateTree(_ change: (inout FileTree) -> Void) {
        guard var tree else {
            return
        }
        change(&tree)
        self.tree = tree
        treeRevision += 1
        refreshPinnedPaths()
    }

    /// Lists `folder` off the main actor, unless its parent isn't listed yet.
    package func load(_ folder: String, animation: Animation? = nil) async {
        guard let request = tree?.request(for: folder) else {
            return
        }
        do {
            let listing = try await FileTreeLister.listInBackground(request)
            withAnimation(animation) {
                updateTree { $0.insert(listing) }
            }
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
}

private struct CachedRows {
    let revision: Int
    let showsAllFiles: Bool
    let pinned: Set<String>
    let rows: [FileTreeNode]
}
