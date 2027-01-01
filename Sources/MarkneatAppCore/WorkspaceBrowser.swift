import Foundation
import MarkneatKit
import Observation

/// A workspace as the watch shows it, without an editor: its folders one at a time, the Pinned and Recent notes, search,
/// and the tag filter (`WorkspaceBrowser+Search.swift`).
@Observable
package final class WorkspaceBrowser {
    /// How many notes the Recent section lists.
    static let recentLimit = 5

    package let workspace: WorkspaceRef
    package let owner = SessionOwner()
    @ObservationIgnored package let services: AppServices
    package private(set) var root: URL?
    /// Whether the root couldn't be listed, as when its folder is gone.
    package private(set) var rootUnreadable = false
    package internal(set) var note: NoteEditor?
    /// What the router asked for, until the screens take it (`takeRequest()`).
    package private(set) var request: WindowRequest?
    /// `WorkspaceViewState.pinnedFiles`, copied as the store's pins change (`refreshPinnedPaths()`).
    package private(set) var pinnedPaths: Set<String> = []
    /// `WorkspaceViewState.recentFiles`, copied as notes open: reading the store's would redraw the Recent section for
    /// every change to every workspace's state.
    private var recentPaths: [String] = []
    package private(set) var tagIndex: WorkspaceTagIndex?
    package internal(set) var tagFilters: [String] = []
    package var searchQuery = "" {
        didSet {
            if searchQuery != oldValue {
                searchQueryChanged()
            }
        }
    }
    package internal(set) var searchResults: [WorkspaceSearchResult] = []
    package internal(set) var isSearching = false

    private var tree: FileTree?
    /// Counts the tree's changes, which every cached list depends on.
    private var treeRevision = 0
    @ObservationIgnored let fileIndexQueue = FileIndexQueue()
    @ObservationIgnored private(set) var rootAccess: FolderAccess?
    @ObservationIgnored private var monitor: (any WorkspaceChangeMonitor)?
    @ObservationIgnored private(set) var isActive = false
    /// The root's first listing, and each request after it, in order.
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored var searching: Task<Void, Never>?
    @ObservationIgnored private var itemsCache: [String: CachedItems] = [:]
    @ObservationIgnored private var listedNotesCache: ListedNotes?
    /// The latest listing of the folders above the Pinned and Recent notes (`listNotesFolders()`).
    @ObservationIgnored private var listingNotes: Task<Void, Never>?
    @ObservationIgnored var filteredFilesCache: BrowserFilteredFiles?
    /// The paths being renamed now, whose marks the gone-file check keeps until `WorkspaceStateStore.itemMoved` carries
    /// them.
    @ObservationIgnored var renamingFrom: Set<String> = []

    package init(workspace: WorkspaceRef, services: AppServices) {
        self.workspace = workspace
        self.services = services
        fileIndexQueue.onIndex = { [weak self] in self?.tagIndex?.reconcile(with: $0) }
    }

    package var name: String {
        services.name(of: workspace)
    }

    // MARK: - Lifecycle

    /// Called as the workspace shows. Returns its first listing, for tests to wait on.
    @discardableResult
    package func activate() -> Task<Void, Never>? {
        guard !isActive else {
            return nil
        }
        isActive = true
        services.windows.register(self)
        if case .internal(let id) = workspace {
            services.workspaces.markUsed(id)
        }
        let state = services.workspaceState.state(for: workspace)
        pinnedPaths = state.pinnedFiles
        recentPaths = state.recentFiles
        tagFilters = state.tagFilters
        request = services.router.takePendingRequest(for: workspace)
        startShowingRoot()
        return showing
    }

    package func deactivate() async {
        guard isActive else {
            return
        }
        isActive = false
        services.windows.unregister(self)
        let note = note
        self.note = nil
        monitor?.stop()
        monitor = nil
        searching?.cancel()
        fileIndexQueue.forget()
        tagIndex?.stop()
        await tagIndex?.flush()
        if let note {
            await letGo(note)
        }
        rootAccess = nil
    }

    /// Lists the root and watches it. Unless `keepingSearch` (the same folder, moved), the search field empties: results
    /// found under another folder name paths that may not be there.
    private func startShowingRoot(keepingSearch: Bool = false) {
        monitor?.stop()
        monitor = nil
        fileIndexQueue.forget()
        if !keepingSearch {
            searchQuery = ""
        }
        let opened = services.open(workspace)
        (root, rootAccess) = (opened?.url, opened?.access)
        let previousTags = tagIndex
        previousTags?.stop()
        tagIndex = root.map { services.tagIndex(of: workspace, at: $0) }
        guard let root else {
            updateTree { $0 = nil }
            Task { await previousTags?.flush() }
            return
        }
        updateTree { $0 = FileTree(root: root) }
        monitor = services.monitor(root) { [weak self] events in
            self?.filesChanged(events)
        }
        checkMarkedFiles()
        if !searchQuery.isEmpty {
            searchQueryChanged()
        }
        showing = Task { [tags = tagIndex] in
            // The index before keeps its tags in the same file.
            await previousTags?.flush()
            await tags?.load()
            await load("")
            await listingNotes?.value
            // After the first listing, which the crawl would only slow; at the root as it is now, as a rename while
            // listing starts another listing that this one is ahead of.
            if isActive, let root = self.root {
                fileIndexQueue.load(root)
            }
        }
    }

    func filesChanged(_ events: [WorkspaceFileEvent]) {
        if let index = fileIndexQueue.index {
            tagIndex?.filesChanged(events, in: index)
        }
        fileIndexQueue.update(for: events)
        services.summaries.filesChanged(events)
        forgetLockedMatches(after: events)
        if events.contains(where: { !$0.flags.isDisjoint(with: [.removed, .renamed, .mustRescan, .rootChanged]) }) {
            checkMarkedFiles()
        }
        for folder in tree?.foldersAffected(by: events) ?? [] {
            Task { await load(folder) }
        }
    }

    /// Forgets the marks this device keeps on files gone while nothing watched, or gone since.
    @discardableResult
    func checkMarkedFiles() -> Task<Void, Never>? {
        let workspace = workspace
        let marked = services.workspaceState.markedFiles(in: workspace)
        guard let root, !marked.isEmpty else {
            return nil
        }
        return Task { [weak self] in
            let gone = await GoneFiles.among(marked, under: root)
            guard let self, self.root == root else {
                return
            }
            let forgotten = gone.filter { path in !renamingFrom.contains { path == $0 || path.hasPrefix($0 + "/") } }
            if !forgotten.isEmpty {
                services.workspaceState.forgetMarks(of: forgotten, in: workspace)
            }
        }
    }

    // MARK: - Folders

    /// `folder`'s items, Markdown and folders only: the watch has no Show All Files. The root leaves out the pinned notes
    /// the Pinned section lists, which other folders keep, as the watch shows one folder at a time.
    package func items(in folder: String) -> [FileTreeNode] {
        let pinned = folder.isEmpty ? pinnedPaths : []
        let revision = treeRevision
        guard let tree else {
            return []
        }
        if let cached = itemsCache[folder], cached.revision == revision, cached.pinned == pinned {
            return cached.items
        }
        let items = (tree.children(of: folder) ?? []).filter { $0.kind != .markdown || !pinned.contains($0.relativePath) }
        itemsCache[folder] = CachedItems(revision: revision, pinned: pinned, items: items)
        return items
    }

    /// The item at `path`, once its folder is listed: pinned or not.
    func node(at path: String) -> FileTreeNode? {
        tree?.children(of: WorkspacePaths.parent(of: path))?.first { $0.relativePath == path }
    }

    package func isLoaded(_ folder: String) -> Bool {
        tree?.isLoaded(folder) == true
    }

    /// Lists `folder` off the main actor, unless its parent isn't listed yet.
    package func load(_ folder: String) async {
        guard let request = tree?.request(for: folder) else {
            return
        }
        do {
            let listing = try await FileTreeLister.listInBackground(request)
            updateTree { $0?.insert(listing) }
            if folder.isEmpty {
                rootUnreadable = false
            }
        } catch {
            updateTree { $0?.unload(folder) }
            if folder.isEmpty {
                rootUnreadable = true
            }
        }
    }

    /// Lists `folder` and the folders above it that aren't listed yet, once the root is: a folder shown again after the
    /// tree started over (`rootMoved()`), or gone, which stays unlisted.
    package func reveal(_ folder: String) async {
        await showing?.value
        await loadFolders(WorkspacePaths.ancestors(of: folder) + [folder])
    }

    /// Lists every folder above `paths` that isn't listed yet, parents first.
    private func loadFolders(above paths: some Sequence<String>) async {
        await loadFolders(paths.flatMap(WorkspacePaths.ancestors(of:)))
    }

    /// Lists every one of `folders` that isn't listed yet, parents first, taken up together: each `updateTree` starts a
    /// listing of the folders still missing. One that can't be listed stays as it was.
    private func loadFolders(_ folders: some Sequence<String>) async {
        guard var listed = tree else {
            return
        }
        var listings: [FileTreeListing] = []
        // A folder's path sorts before those inside it.
        for folder in Set(folders).sorted() where !listed.isLoaded(folder) {
            guard let request = listed.request(for: folder), let listing = try? await FileTreeLister.listInBackground(request) else {
                continue
            }
            listed.insert(listing)
            listings.append(listing)
        }
        if !listings.isEmpty {
            updateTree { tree in listings.forEach { tree?.insert($0) } }
        }
    }

    /// Changes the tree, after which a note Pinned or Recent lists may be in a folder it can list now: one another
    /// device's pin named before its folder arrived.
    private func updateTree(_ change: (inout FileTree?) -> Void) {
        change(&tree)
        treeRevision += 1
        listNotesFolders()
    }

    // MARK: - Pinned and Recent

    /// The Pinned section's notes, each once its folder is listed.
    package func pinnedFiles() -> [FileTreeNode] {
        listedNotes().pinned
    }

    /// The notes opened last, newest first, but not those pinned.
    package func recentFiles() -> [FileTreeNode] {
        listedNotes().recent
    }

    package func isPinned(_ path: String) -> Bool {
        pinnedPaths.contains(path)
    }

    /// Pins or unpins `path`, a note.
    package func setPinned(_ isPinned: Bool, _ path: String) {
        guard !isPinned || MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: path)) else {
            return
        }
        services.workspaceState.setPinned(isPinned, path, in: workspace)
        refreshPinnedPaths()
    }

    private func listedNotes() -> ListedNotes {
        let key = ListedNotes.Key(revision: treeRevision, pinned: pinnedPaths, recent: recentPaths)
        if let cached = listedNotesCache, cached.key == key {
            return cached
        }
        let pinned = notes(at: key.pinned).sorted { WorkspaceViewState.pinnedOrder($0.relativePath, $1.relativePath) }
        let recent = key.recent.filter { !key.pinned.contains($0) }
        let listed = Dictionary(notes(at: recent).map { ($0.relativePath, $0) }) { first, _ in first }
        let notes = ListedNotes(key: key, pinned: pinned, recent: Array(recent.compactMap { listed[$0] }.prefix(Self.recentLimit)))
        listedNotesCache = notes
        return notes
    }

    /// The Markdown files at `paths` that their folders' listings hold, in no order.
    private func notes(at paths: some Sequence<String>) -> [FileTreeNode] {
        paths.compactMap { path in
            tree?.children(of: WorkspacePaths.parent(of: path))?.first { $0.relativePath == path && $0.kind == .markdown }
        }
    }

    /// Lists the folders above the notes Pinned and Recent may list, which show without their folders being opened: every
    /// recent one the store keeps, as those first may be gone (renamed on another device).
    private func listNotesFolders() {
        let paths = Array(pinnedPaths) + recentPaths
        guard let tree, paths.contains(where: { WorkspacePaths.ancestors(of: $0).contains { !tree.isLoaded($0) } }) else {
            return
        }
        listingNotes = Task { await loadFolders(above: paths) }
    }

    // MARK: - Notes

    /// Lists `path` first under Recent, from a folder the browser may not have listed (a search's).
    func noteOpened(_ path: String) {
        services.workspaceState.fileOpened(path, in: workspace)
        refreshNotePaths()
    }

    /// Takes up the store's pins and recent notes, once an item they may list moved or went.
    func refreshNotePaths() {
        recentPaths = services.workspaceState.state(for: workspace).recentFiles
        refreshPinnedPaths()
    }

    /// Hands over what the router asked for, once.
    package func takeRequest() -> WindowRequest? {
        defer { request = nil }
        return request
    }

    // MARK: - Summaries and tags

    package func summary(for node: FileTreeNode) -> FileSummary? {
        services.summaries.summary(for: node)
    }

    package func watch(_ summary: FileSummary) async {
        await services.summaries.watch(summary)
    }

    /// A note's tags, for its row.
    package func tags(for node: FileTreeNode) -> FileTags? {
        node.kind == .markdown ? tagIndex?.tags(for: node.relativePath) : nil
    }
}

// MARK: - Windowing

extension WorkspaceBrowser: WorkspaceWindowing {
    @discardableResult
    package func carryOut(_ request: WindowRequest) -> Task<Void, Never> {
        let previous = showing
        let task = Task {
            await previous?.value
            if isActive {
                self.request = request
            }
        }
        showing = task
        return task
    }

    package var openFile: String? {
        note?.path
    }

    /// It has no canvas.
    package func keepSketch() {}

    /// One browser shows notes at a time, so none waits for another's to be let go.
    package func fileReleased(at url: URL) {}

    package func closeOpenFile(trashing path: String?) async {
        guard let note, path.map({ note.path == $0 || note.path.hasPrefix($0 + "/") }) ?? true else {
            return
        }
        await lose(note)
    }

    package func rootMoved() {
        if isActive {
            startShowingRoot(keepingSearch: true)
            if let root, let note {
                note.session.restore(to: root.appendingPathComponent(note.path))
            }
        }
    }

    package func openedAgain(as workspace: WorkspaceRef) {
        if root == nil {
            rootMoved()
        }
    }

    /// The watch opens none.
    package func followFileAlone() {}

    /// Takes up the store's pins, listing the folders above them.
    package func refreshPinnedPaths() {
        let pinned = services.workspaceState.state(for: workspace).pinnedFiles
        if pinned != pinnedPaths {
            pinnedPaths = pinned
        }
        listNotesFolders()
    }

    package func suspendWatching() {
        monitor?.suspend()
    }

    package func resumeWatching() {
        monitor?.resume()
    }

    /// Stops indexing the workspace, which is gone, writing nothing more.
    package func dropTags() {
        tagIndex?.stop()
        tagIndex = nil
    }

    package func forgetChangedTags() async {
        await tagIndex?.forgetChangedTags()
    }

    package func notesLocked(at urls: [URL]) {
        let paths = root.map { root in urls.compactMap { WorkspacePaths.relativePath(of: $0, in: root) } } ?? []
        guard !paths.isEmpty else {
            return
        }
        tagIndex?.notesLocked(paths)
        forgetSearchMatches(in: Set(paths))
    }

    /// `path` came back from Recently Deleted: what this device remembered of it comes back too.
    package func cameBack(_ path: String, marks: ItemMarks) async {
        services.workspaceState.restore(marks, in: workspace)
        // A file index that never heard it go lists it still, and won't tell the tag index it's back.
        tagIndex?.itemsCameBack(fileIndexQueue.index?.files.filter { $0 == path || $0.hasPrefix(path + "/") } ?? [])
        refreshPinnedPaths()
        await reloadFolders(of: [], beside: path)
    }

    package func reloadFolders(of companions: [String], beside path: String) async {
        let folder = WorkspacePaths.parent(of: path)
        let paths = [path] + companions.map { folder.isEmpty ? $0 : folder + "/" + $0 }
        for folder in [""] + Set(paths.flatMap(WorkspacePaths.ancestors(of:))).sorted() {
            await load(folder)
        }
    }

    package func finishForQuit() async {
        await tagIndex?.flush()
    }

    package func finishForBackground() async {
        await tagIndex?.flush()
    }

    package func finishForGate() async {}
}

/// What `WorkspaceBrowser.items(in:)` listed, and what it listed them from.
private struct CachedItems {
    let revision: Int
    let pinned: Set<String>
    let items: [FileTreeNode]
}

/// The Pinned and Recent sections' notes, and what they were listed from.
private struct ListedNotes {
    struct Key: Equatable {
        let revision: Int
        let pinned: Set<String>
        let recent: [String]
    }

    let key: Key
    let pinned: [FileTreeNode]
    let recent: [FileTreeNode]
}
