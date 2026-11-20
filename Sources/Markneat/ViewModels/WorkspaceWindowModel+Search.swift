import AppKit
import Foundation
import MarkneatKit

/// One file Quick Open lists: its name and folder, and which of their characters the query matched.
struct QuickOpenResult: Identifiable, Equatable {
    let path: String
    let name: String
    /// The folder it's in, from the workspace's root; empty at the root.
    let folder: String
    /// Matched characters, as character offsets into `name` and `folder`.
    let nameMatches: [Int]
    let folderMatches: [Int]

    var id: String { path }
}

/// What Quick Open's results are shaped from.
struct QuickOpenKey: Equatable {
    let query: String
    let files: [String]
    let recents: [String]
}

/// The workspace's file index, and what reads it: Quick Open (File ▸ Quick Open…, ⇧⌘O) and the sidebar's search
/// (Edit ▸ Find ▸ Find in Workspace…, ⇧⌘F).
extension WorkspaceWindowModel {
    /// How many files Quick Open lists, and the debounce before typing in the search field searches.
    static let quickOpenLimit = 60
    static let searchDelay = Duration.milliseconds(200)

    // MARK: - File index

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

    /// Drops the index, as the window's folder changes or the window closes, stopping a crawl under way.
    func forgetFileIndex() {
        indexGeneration += 1
        indexing?.cancel()
        indexing = nil
        fileIndex = nil
    }

    /// Waits for the crawl or update under way.
    func fileIndexSettled() async -> WorkspaceFileIndex? {
        while let task = indexing {
            await task.value
            if indexing == task {
                break
            }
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
        indexing = task
        Task { [weak self] in
            await task.value
            if self?.indexing == task {
                self?.indexing = nil
            }
        }
    }

    // MARK: - Quick Open

    /// The window this model shows in, whose keyboard Quick Open takes and gives back.
    var hostWindow: NSWindow? {
        services.windows.window(of: self)
    }

    func showQuickOpen() {
        quickOpenHandsOnKeyboard = false
        quickOpenPick = nil
        quickOpenPickAsked = nil
        quickOpenQuery = ""
        showsQuickOpen = true
        loadFileIndex()
    }

    func closeQuickOpen() {
        showsQuickOpen = false
    }

    /// Quick Open appeared: the window lets go of the keyboard, for its field to take once the field is in the window.
    /// The editor's text views hold the keyboard outside SwiftUI's focus, and keep it from a field focused as it
    /// appears, where typing meant for the field would go into the document.
    func quickOpenAppeared() {
        let window = hostWindow
        keyboardBeforeQuickOpen = Self.keyboardHolder(window?.firstResponder)
        // A field taking the keyboard back selects all its text, where the next key would replace it.
        keyboardFieldSelection = (window?.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.selectedRange() : nil }
        window?.makeFirstResponder(nil)
    }

    /// What holds the keyboard as `responder`: a text field rather than the window's field editor it holds it through,
    /// which another field (Quick Open's) takes over.
    static func keyboardHolder(_ responder: NSResponder?) -> NSResponder? {
        (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder
    }

    /// Quick Open closed: unless it handed the keyboard on, the keyboard goes back where it was, once the field (whose
    /// editor holds it until the field leaves the window) is gone.
    func quickOpenDisappeared() {
        guard !quickOpenHandsOnKeyboard else {
            return
        }
        Task { [weak self] in
            self?.giveKeyboardBack()
        }
    }

    /// Gives the keyboard back to what had it before Quick Open, if nothing has taken it since and Quick Open isn't
    /// showing again: not to a view put away meanwhile (a block scrolled off, a reload), where typing would go nowhere,
    /// nor to a block's view showing another block since (`EditorController.keyboardReturn(for:)`). Returns what took
    /// it.
    @discardableResult
    func giveKeyboardBack() -> NSResponder? {
        // A Quick Open showing again keeps what had the keyboard before it.
        guard !showsQuickOpen else {
            return nil
        }
        let responder = keyboardBeforeQuickOpen as? NSView
        keyboardBeforeQuickOpen = nil
        guard let window = hostWindow, window.firstResponder == nil || window.firstResponder === window,
              let responder, responder.window === window, !responder.isHiddenOrHasHiddenAncestor else {
            return nil
        }
        let returned = document?.renderedEditor.keyboardReturn(for: responder) ?? responder
        guard window.makeFirstResponder(returned) else {
            return nil
        }
        if let selection = keyboardFieldSelection, let editor = (returned as? NSTextField)?.currentEditor() {
            let length = (editor.string as NSString).length
            let location = min(selection.location, length)
            editor.selectedRange = NSRange(location: location, length: min(selection.length, length - location))
        }
        return returned
    }

    /// The open file's editor takes the keyboard, with the caret at its start once the file has loaded, if nothing else
    /// has it by then; for a file another window has, the sidebar's list does, as when the file is picked there.
    func focusOpenFileIfFree() {
        guard let document else {
            return
        }
        switch document.content {
        case .elsewhere:
            wantsListFocus = true
        case .session:
            if showsSource {
                document.editor.focusIfFree()
            } else {
                document.renderedEditor.focus(at: DocumentPosition(index: 0, offset: 0))
            }
        }
    }

    /// The files Quick Open lists for its query: with none, the files opened lately, then the rest by name; with one, the
    /// files it matches, best first, a file opened lately breaking a near tie.
    var quickOpenResults: [QuickOpenResult] {
        let key = QuickOpenKey(
            query: quickOpenQuery,
            files: fileIndex?.files ?? [],
            recents: services.workspaceState.state(for: workspace).recentFiles
        )
        if let cache = quickOpenCache, cache.key == key {
            return cache.results
        }
        let results = Self.rank(key)
        quickOpenCache = (key, results)
        return results
    }

    /// Opens `path` with the caret at its start, once it's loaded, if nothing else has taken the keyboard by then: a
    /// file slow to load mustn't take typing meant for whatever the person moved on to. The file already open just keeps
    /// its place, unless a switch away from it is under way, which the pick then takes back. A pick that opens nothing
    /// (its file went, the file open wouldn't save) gives the keyboard back; discarding the edits that wouldn't save goes
    /// on to the pick (`discardUnsavedEdits(then:)`), whose file takes it then.
    func openQuickly(_ path: String) {
        guard path != openFile || switchesUnderway > 0 else {
            closeQuickOpen()
            return
        }
        // The file being left gets the keyboard back at once, as on Escape: the switch back to it goes ahead, and typing
        // meanwhile lands in the file the person is headed for.
        quickOpenHandsOnKeyboard = path != openFile
        showsQuickOpen = false
        quickOpenPick = path
        let leaving = document
        let opening = reveal(path)
        Task { [weak self] in
            await opening.value
            guard let self else {
                return
            }
            // The question about discarding edits that won't save decides where the keyboard goes.
            if quickOpenPickAsked == path {
                return
            }
            if quickOpenPick == path {
                quickOpenPick = nil
            }
            // A pick of the file being left that stayed open (the switch away refused) keeps its caret where it was.
            if openFile == path, leaving == nil || document !== leaving {
                if !showsQuickOpen {
                    keyboardBeforeQuickOpen = nil
                }
                focusOpenFileIfFree()
            } else if switchesUnderway == 0 {
                // Not while a newer switch (from Finder, a link) heads elsewhere.
                giveKeyboardBack()
            }
        }
    }

    static func rank(_ key: QuickOpenKey) -> [QuickOpenResult] {
        let matcher = FuzzyMatcher(query: key.query)
        let present = Set(key.files)
        var seen: Set<String> = []
        let recents = key.recents.filter { present.contains($0) && seen.insert($0).inserted }
        if matcher.isEmpty {
            let recent = Set(recents)
            return (recents + key.files.filter { !recent.contains($0) }).prefix(quickOpenLimit).map { result(for: $0, matches: []) }
        }
        let recency = Dictionary(recents.enumerated().map { ($1, $0) }) { first, _ in first }
        let scored = key.files.compactMap { path -> (path: String, match: FuzzyMatch)? in
            guard let match = matcher.match(path) else {
                return nil
            }
            // A file opened lately wins a near tie, the latest most.
            let bonus = recency[path].map { max(4 - $0 / 5, 1) } ?? 0
            return (path, FuzzyMatch(score: match.score + bonus, positions: match.positions))
        }
        let best = scored.sorted { lhs, rhs in
            if lhs.match.score != rhs.match.score {
                return lhs.match.score > rhs.match.score
            }
            if lhs.path.count != rhs.path.count {
                return lhs.path.count < rhs.path.count
            }
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
        return best.prefix(quickOpenLimit).map { result(for: $0.path, matches: $0.match.positions) }
    }

    private static func result(for path: String, matches: [Int]) -> QuickOpenResult {
        let folder = WorkspacePaths.parent(of: path)
        let nameStart = folder.isEmpty ? 0 : folder.count + 1
        return QuickOpenResult(
            path: path,
            name: String(path.dropFirst(nameStart)),
            folder: folder,
            nameMatches: matches.filter { $0 >= nameStart }.map { $0 - nameStart },
            folderMatches: matches.filter { $0 < folder.count }
        )
    }

    // MARK: - Search

    /// Puts the keyboard in the sidebar's search field, showing the sidebar first, and closing Quick Open, which hands it
    /// on.
    func findInWorkspace() {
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
            self?.searchResults = []
            var results: [WorkspaceSearchResult] = []
            for await result in WorkspaceSearcher.search(query, in: index.files, root: index.root) {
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

    /// Opens `path` and selects `match` in it, in whichever mode shows it, once the file has loaded.
    func openSearchMatch(_ match: WorkspaceSearchMatch, in path: String) async {
        // The match takes the keyboard once its file is ready, unless the person has given it to something else by then
        // (`EditorController.select(from:to:)`); the results list's hold on it isn't that.
        hostWindow?.makeFirstResponder(nil)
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
            // Source mode shows the file's text: its UTF-8 offsets as the text view's UTF-16 ones.
            let text = document.editor.currentText()
            let utf8 = text.utf8
            guard let start = utf8.index(utf8.startIndex, offsetBy: match.sourceRange.lowerBound, limitedBy: utf8.endIndex),
                  let end = utf8.index(utf8.startIndex, offsetBy: match.sourceRange.upperBound, limitedBy: utf8.endIndex) else {
                return
            }
            let location = text.utf16.distance(from: text.utf16.startIndex, to: start)
            document.editor.select(location, length: text.utf16.distance(from: start, to: end))
            document.editor.focusIfFree()
        } else if let start = loaded.position(atSourceOffset: match.sourceRange.lowerBound),
                  let end = loaded.position(atSourceOffset: match.sourceRange.upperBound) {
            document.renderedEditor.select(from: start, to: max(end, start))
        }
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
