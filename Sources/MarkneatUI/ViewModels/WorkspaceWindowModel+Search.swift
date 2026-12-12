import MarkneatEditorCore
import Foundation
import MarkneatKit

/// The workspace's file index, and what reads it: Quick Open (File ▸ Quick Open…, ⇧⌘O, `WorkspaceWindowModel+QuickOpen.swift`)
/// and the sidebar's search (Edit ▸ Find ▸ Find in Workspace…, ⇧⌘F).
extension WorkspaceWindowModel {
    /// The debounce before typing in the search field searches.
    static let searchDelay = Duration.milliseconds(200)

    // MARK: - File index

    /// The crawl or index update under way last, which the next one waits for.
    var indexing: Task<Void, Never>? {
        indexingChain.last
    }

    /// Crawls the workspace the first time Quick Open or search needs its files; FSEvents keep it current after.
    func loadFileIndex() {
        guard fileIndex == nil, indexing == nil, let root else {
            return
        }
        enqueueIndexing { _ in await WorkspaceFileIndex.crawl(root) }
    }

    /// Applies FSEvents' changes to the index, after any crawl or update before them.
    func updateFileIndex(for events: [WorkspaceFileEvent]) {
        guard fileIndex != nil || indexing != nil else {
            return
        }
        enqueueIndexing { index in await index?.updated(for: events) }
    }

    /// Drops the index, as the window's folder changes or the window closes, stopping every crawl and update under way:
    /// an update queued behind a crawl doesn't stop the crawl it waits on.
    func forgetFileIndex() {
        indexGeneration += 1
        indexingChain.forEach { $0.cancel() }
        indexingChain = []
        fileIndex = nil
    }

    /// Waits for the crawl or update under way as it's called, and, while there's no index yet, for the crawl that
    /// makes one; not for updates queued after, which files changing all the time (a build writing into the workspace)
    /// would keep coming.
    func fileIndexSettled() async -> WorkspaceFileIndex? {
        var waited = indexing
        await waited?.value
        // Each task once: one finished stays in the chain until its clean-up runs.
        while fileIndex == nil, let task = indexing, task != waited {
            waited = task
            await task.value
        }
        return fileIndex
    }

    /// Runs `update` on the index once every earlier one has, and keeps its result unless the folder changed meanwhile.
    private func enqueueIndexing(_ update: @escaping (WorkspaceFileIndex?) async -> WorkspaceFileIndex?) {
        let generation = indexGeneration
        let previous = indexing
        let task = Task { [weak self] in
            await previous?.value
            guard let self, indexGeneration == generation else {
                return
            }
            let updated = await update(fileIndex)
            guard indexGeneration == generation, let updated, updated != fileIndex else {
                return
            }
            fileIndex = updated
        }
        indexingChain.append(task)
        Task { [weak self] in
            await task.value
            self?.indexingChain.removeAll { $0 == task }
        }
    }

    // MARK: - Search

    /// Puts the keyboard in the sidebar's search field, showing the sidebar first, and closing Quick Open, which hands it
    /// on.
    package func findInWorkspace() {
        if showsQuickOpen {
            quickOpenHandsOnKeyboard = true
            closeQuickOpen()
        }
        if columnVisibility == .detailOnly {
            columnVisibility = .all
        }
        wantsSearchFocus = true
        loadFileIndex()
    }

    /// Searches again a moment after typing pauses, dropping the search before; an empty field clears the results.
    func searchQueryChanged() {
        searching?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searching = nil
            searchResults = []
            isSearching = false
            return
        }
        loadFileIndex()
        isSearching = true
        let clock = services.clock
        searching = Task { [weak self] in
            do {
                try await clock.sleep(for: Self.searchDelay)
            } catch {
                return
            }
            let index = await self?.fileIndexSettled()
            guard !Task.isCancelled else {
                return
            }
            guard let index else {
                // No folder to search.
                self?.isSearching = false
                return
            }
            let files = await self?.searchedFiles(in: index)
            guard !Task.isCancelled else {
                return
            }
            guard let files else {
                self?.searchResults = []
                self?.isSearching = false
                return
            }
            self?.searchResults = []
            var results: [WorkspaceSearchResult] = []
            for await result in WorkspaceSearcher.search(query, in: files, root: index.root) {
                guard !Task.isCancelled else {
                    return
                }
                results.append(result)
                self?.searchResults = results
            }
            guard !Task.isCancelled else {
                return
            }
            self?.isSearching = false
        }
    }

    /// `index`'s files, or with tags filtered by, the notes `filteredFiles()` lists, once the tag index has read every
    /// file: searching all to drop the rest after would spend `WorkspaceSearcher.maxMatches` on them. `nil` once the
    /// tag index is dropped.
    private func searchedFiles(in index: WorkspaceFileIndex) async -> [String]? {
        guard !tagFilters.isEmpty else {
            return index.files
        }
        // The last search's, maybe of files the filter now leaves out, would show meanwhile with no spinner.
        if tagIndex?.isComplete == false {
            searchResults = []
        }
        for await isComplete in Observations({ [weak self] in self?.tagIndex?.isComplete }) {
            guard let isComplete, !Task.isCancelled else {
                return nil
            }
            if isComplete {
                return filteredFiles().map(\.relativePath)
            }
        }
        return nil
    }

    /// Opens `result`'s file and selects `match` in it, in whichever mode shows it, once the file has loaded: where its
    /// text is now, which edits since the search, saved or not, may have moved (`WorkspaceSearcher.relocated`). A match
    /// whose text is gone only gives the file the keyboard; a later click wins over this one.
    package func openSearchMatch(_ match: WorkspaceSearchMatch, in result: WorkspaceSearchResult) async {
        let path = result.path
        searchMatchOpenings += 1
        let opening = searchMatchOpenings
        // The match takes the keyboard once its file is ready, unless the person has given it to something else by then
        // (`EditorController.select(from:to:in:)`); the results list's hold on it isn't that.
        hostWindow?.dropKeyboard()
        await reveal(path).value
        guard openFile == path, let document, let session = document.session, await Self.ready(session), self.document === document,
              let loaded = session.document else {
            return
        }
        if showsSource {
            // Source mode loads the text once the session is ready, which may not have happened yet.
            guard await textLoaded(document) else {
                return
            }
            // Source mode shows the text as typed: the match's UTF-8 offsets there, as the text view's UTF-16 ones.
            let text = document.editor.currentText()
            let revision = document.revision
            let range = await Self.relocated(match, query: result.query, in: text)
            // Typing or a reload meanwhile would move the match from where it was found.
            guard opening == searchMatchOpenings, self.document === document, showsSource, document.revision == revision else {
                return
            }
            let utf8 = text.utf8
            if let range, let start = utf8.index(utf8.startIndex, offsetBy: range.lowerBound, limitedBy: utf8.endIndex),
               let end = utf8.index(start, offsetBy: range.count, limitedBy: utf8.endIndex) {
                let location = text.utf16.distance(from: text.utf16.startIndex, to: start)
                document.editor.select(location, length: text.utf16.distance(from: start, to: end))
            }
            document.editor.focusIfFree()
        } else {
            // Placed in the document as it is now, which a reload or an edit meanwhile would make stale.
            let generation = session.contentGeneration
            let place = await WorkspaceSearcher.place(of: match, query: result.query, in: loaded, isEdited: session.hasUnsavedChanges)
            guard opening == searchMatchOpenings, self.document === document, !showsSource, session.contentGeneration == generation else {
                return
            }
            if let place {
                document.renderedEditor.select(from: place.start, to: place.end, in: loaded)
            } else {
                // Where the caret was in this file, or one at its start, as a file opened any other way gets.
                document.renderedEditor.focus(at: document.renderedEditor.lastCaret() ?? DocumentPosition(index: 0, offset: 0))
            }
        }
    }

    /// `WorkspaceSearcher.relocated(_:query:in:)`, off the main actor, since a file it moved in is searched again whole.
    @concurrent
    private static func relocated(_ match: WorkspaceSearchMatch, query: String, in text: String) async -> Range<Int>? {
        WorkspaceSearcher.relocated(match, query: query, in: text)
    }

    /// Waits for source mode's editor to hold `document`'s text; `false` when the window moved on to another file or
    /// mode first.
    private func textLoaded(_ document: OpenDocument) async -> Bool {
        for await (loaded, current) in Observations({ (document.isTextLoaded, self.document === document && self.showsSource) }) {
            if !current {
                return false
            }
            if loaded {
                return true
            }
        }
        return false
    }

    /// Waits for `session` to finish loading; `false` when it failed or closed instead.
    private static func ready(_ session: DocumentSession) async -> Bool {
        for await phase in Observations({ session.phase }) {
            switch phase {
            case .ready:
                return true
            case .failed, .closed:
                return false
            case .loading:
                continue
            }
        }
        return false
    }
}
