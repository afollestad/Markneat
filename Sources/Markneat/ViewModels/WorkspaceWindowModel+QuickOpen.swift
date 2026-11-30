import AppKit
import Foundation
import MarkneatKit

/// One file Quick Open lists: its name and folder, and which of their characters the query matched.
nonisolated struct QuickOpenResult: Identifiable, Equatable, Sendable {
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
nonisolated struct QuickOpenKey: Equatable, Sendable {
    let query: String
    let files: [String]
    let recents: [String]
}

/// Quick Open (File ▸ Quick Open…, ⇧⌘O): ranking the workspace's files for what's typed, opening the pick, and where
/// the keyboard goes meanwhile.
extension WorkspaceWindowModel {
    /// How many files Quick Open lists.
    nonisolated static let quickOpenLimit = 60

    /// The window this model shows in, whose keyboard Quick Open takes and gives back.
    var hostWindow: NSWindow? {
        services.windows.window(of: self)
    }

    func showQuickOpen() {
        quickOpenHandsOnKeyboard = false
        quickOpenPick = nil
        quickOpenPickAsked = nil
        quickOpenQuery = ""
        quickOpenSubmitted = nil
        showsQuickOpen = true
        loadFileIndex()
        // Results ranked for another query, or other files, mustn't show for a moment as these are ranked; with nothing
        // typed there's nothing to rank, so the files at hand list at once.
        let key = quickOpenKey
        if quickOpenRankedKey != key {
            quickOpenResults = fileIndex == nil ? [] : Self.unranked(key)
            quickOpenRankedKey = fileIndex == nil ? nil : key
        }
        rankQuickOpen()
    }

    /// Escape, a click outside, or Find in Workspace…: nothing Return asked for before its results came opens now.
    func closeQuickOpen() {
        showsQuickOpen = false
        quickOpenSubmitted = nil
        quickOpenRanker?.cancel()
        quickOpenRanker = nil
    }

    /// The query `quickOpenResults` were ranked for.
    var quickOpenRankedQuery: String? {
        quickOpenRankedKey?.query
    }

    /// Whether `quickOpenResults` were ranked among the files as they are now, which the panel's "No Matching Files"
    /// waits for; it stays as more is typed, until that's ranked, rather than flickering at each key. The files opened
    /// lately aside, which only reorder them, and are read from every workspace's states, which would redraw the panel
    /// for other windows' writes.
    var quickOpenRankedTheFiles: Bool {
        guard let ranked = quickOpenRankedKey, let index = fileIndex else {
            return false
        }
        return ranked.files == index.files
    }

    /// What Quick Open's results are ranked from, read on the main actor.
    private var quickOpenKey: QuickOpenKey {
        QuickOpenKey(
            query: quickOpenQuery,
            files: fileIndex?.files ?? [],
            recents: services.workspaceState.state(for: workspace).recentFiles
        )
    }

    /// Ranks Quick Open's results off the main actor whenever what's typed, the files, or the files opened lately
    /// change, until it closes: thousands of files take tens of milliseconds, which would hold up each key typed. Changes
    /// made while one ranks wait for it, and only the latest is ranked then. Other windows' writes to the workspace
    /// states wake this, but rank nothing again; the panel reads only the results, so they don't redraw it either.
    private func rankQuickOpen() {
        quickOpenRanker?.cancel()
        quickOpenRanker = Task { [weak self] in
            var ranked = self?.quickOpenRankedKey
            for await key in Observations({ [weak self] in self?.showsQuickOpen == true ? self?.quickOpenKey : nil }) {
                guard let key, !Task.isCancelled else {
                    return
                }
                guard key != ranked else {
                    continue
                }
                ranked = key
                self?.quickOpenRankings += 1
                let results = await Self.rank(key)
                guard let self, !Task.isCancelled else {
                    return
                }
                quickOpenResults = results
                quickOpenRankedKey = key
                if quickOpenSubmitted == key.query, showsQuickOpen, key == quickOpenKey {
                    quickOpenSubmitted = nil
                    if let best = results.first {
                        openQuickly(best.path)
                    }
                }
            }
        }
    }

    /// Return in Quick Open: opens the result at `selection`, the one showing chosen, even among results ranked before
    /// the files last changed (`openQuickly(_:)` opens nothing for one gone since). While the results are still those
    /// of an earlier query, or there are none yet for files found since, the best match for what's typed opens once
    /// it's ranked, rather than a file the person has typed past.
    func submitQuickOpen(selection: Int) {
        guard quickOpenRankedQuery == quickOpenQuery else {
            quickOpenSubmitted = quickOpenQuery
            return
        }
        if quickOpenResults.indices.contains(selection) {
            openQuickly(quickOpenResults[selection].path)
        } else if quickOpenRankedKey != quickOpenKey {
            quickOpenSubmitted = quickOpenQuery
        }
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
    /// showing again. A block's view put away meanwhile (a block scrolled off, a reload), or showing another block since,
    /// hands it to its block where that still is, or to the view (`EditorController.keyboardReturn(for:)`); any other
    /// view put away gets nothing, as typing there would go nowhere. Returns what took it.
    @discardableResult
    func giveKeyboardBack() -> NSResponder? {
        // A Quick Open showing again keeps what had the keyboard before it.
        guard !showsQuickOpen else {
            return nil
        }
        let responder = keyboardBeforeQuickOpen as? NSView
        keyboardBeforeQuickOpen = nil
        guard let window = hostWindow, window.firstResponder == nil || window.firstResponder === window, let responder else {
            return nil
        }
        // Asked first: a block's view the pool hid is no longer one to give it to, nor one it reused for another block.
        let returned = document?.renderedEditor.keyboardReturn(for: responder) ?? responder
        guard returned.window === window, !returned.isHiddenOrHasHiddenAncestor, window.makeFirstResponder(returned) else {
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
            wantsListFocus = .ifFree
        case .session:
            if showsSource {
                document.editor.focusIfFree()
            } else {
                document.renderedEditor.focus(at: DocumentPosition(index: 0, offset: 0))
            }
        }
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

    /// The files Quick Open lists for `key`'s query: with none, the files opened lately, then the rest by name; with
    /// one, the files it matches, best first, a file opened lately breaking a near tie. The files are scored in a slice a
    /// core.
    @concurrent
    static func rank(_ key: QuickOpenKey) async -> [QuickOpenResult] {
        let matcher = FuzzyMatcher(query: key.query)
        if matcher.isEmpty {
            return unranked(key)
        }
        let present = Set(key.files)
        var seen: Set<String> = []
        let recents = key.recents.filter { present.contains($0) && seen.insert($0).inserted }
        let recency = Dictionary(recents.enumerated().map { ($1, $0) }) { first, _ in first }
        let files = key.files
        let sliceLength = max(files.count / ProcessInfo.processInfo.activeProcessorCount + 1, 1_024)
        let slices = await withTaskGroup(of: (start: Int, scored: [(path: String, match: FuzzyMatch)]).self) { group in
            for start in stride(from: 0, to: files.count, by: sliceLength) {
                group.addTask {
                    let scored = files[start..<min(start + sliceLength, files.count)].compactMap { path -> (path: String, match: FuzzyMatch)? in
                        guard let match = matcher.match(path) else {
                            return nil
                        }
                        // A file opened lately wins a near tie, the latest most.
                        let bonus = recency[path].map { max(4 - $0 / 5, 1) } ?? 0
                        return (path, FuzzyMatch(score: match.score + bonus, positions: match.positions))
                    }
                    return (start, scored)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        // In the files' order, whichever slice finished first, so paths the sort below calls equal keep theirs.
        let scored = slices.sorted { $0.start < $1.start }.flatMap(\.scored)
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

    /// What Quick Open lists with nothing typed: the files opened lately that are still there, the latest first, then
    /// the rest in the index's order. Nothing is matched, so `showQuickOpen()` lists them at once.
    nonisolated static func unranked(_ key: QuickOpenKey) -> [QuickOpenResult] {
        let recent = Set(key.recents)
        var present: Set<String> = []
        var rest: [String] = []
        for path in key.files {
            if recent.contains(path) {
                present.insert(path)
            } else if rest.count < quickOpenLimit {
                rest.append(path)
            }
        }
        var seen: Set<String> = []
        let recents = key.recents.filter { present.contains($0) && seen.insert($0).inserted }
        return (recents + rest).prefix(quickOpenLimit).map { result(for: $0, matches: []) }
    }

    private nonisolated static func result(for path: String, matches: [Int]) -> QuickOpenResult {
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
}
