import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Check Document Now (⌘;), Show Spelling and Grammar, and the spelling panel's Find Next, Change, and Ignore, over the
/// whole document in either mode: the next misspelling a view marks, from the selection's end and around.
extension EditorWindowTests {
    /// `markdown` in a list checking spelling (or not), the caret at the start, the spelling panel a stand-in.
    private static func checkingDocument(_ markdown: String, spelling: Bool = true) -> (Editing, PanelRecord) {
        let editing = Editing(markdown)
        editing.list.checkText(spelling: spelling, grammar: false)
        editing.place(0, 0)
        let panel = PanelRecord()
        editing.list.spelling.documentCheck.panel = panel.panel
        return (editing, panel)
    }

    /// Check Document Now as AppKit sends it, waiting for it to select what it found.
    private static func checkDocumentNow(_ editing: Editing) async throws {
        editing.focused?.checkSpelling(nil)
        try await finished(editing.list.spelling.documentCheck)
    }

    private static func finished(_ check: DocumentSpellingCheck) async throws {
        try await waitUntil { check.task == nil }
    }

    /// The text selected in the block with the keyboard.
    private static func selectedText(_ editing: Editing) -> String? {
        editing.focused.map { ($0.string as NSString).substring(with: $0.selectedRange()) }
    }

    /// Each in turn, past blocks not shown, skipping code, a link, and the words a file ignores, and around from the
    /// start once past the last; the panel shows each.
    @Test
    func checkDocumentNowGoesFromBlockToBlockAndAround() async throws {
        let filler = (0..<60).map { "Filler paragraph \($0) spelled right." }.joined(separator: "\n\n")
        let (editing, panel) = Self.checkingDocument("""
        Some brwn text.

        ```
        let wrnog = 1
        ```

        A `codde` and [linnk](https://x.y) and wrdd.

        \(filler)

        | tablle | b |
        | - | - |

        """)
        defer { editing.close() }
        editing.controller.ignoredWords.words.append("wrdd")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "brwn")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "tablle")
        #expect(editing.caret?.index == 63)
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "brwn")
        #expect(panel.words == ["brwn", "tablle", "brwn"])
    }

    /// A footnote's marker is checked as nothing, however its label is spelled: the next misspelling is past it.
    @Test
    func checkDocumentNowPassesOverAMarker() async throws {
        let (editing, panel) = Self.checkingDocument("Cited[^speling] in brwn text.\n\n[^speling]: A note.\n")
        defer { editing.close() }
        #expect(editing.text(0) == "Cited\u{FFFC} in brwn text.")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "brwn")
        #expect(panel.words.first == "brwn")
    }

    /// Checked a few blocks at a time, past code long enough to be passed over and code short enough to be checked as
    /// spaces, and around from the start, past where it began.
    @Test
    func checkDocumentNowFindsAcrossManyChecks() async throws {
        let code = (0..<120).map { "let wrnog\($0) = 1" }.joined(separator: "\n")
        let (editing, _) = Self.checkingDocument("""
        First paragraph spelled right.

        Second has qwrt in it.

        ```
        x = brwnn
        ```

        Third paragraph spelled right.

        ```
        \(code)
        ```

        Fourth has wrdd in it.

        """)
        defer { editing.close() }
        editing.list.spelling.documentCheck.chunkLength = 40
        editing.place(1, 12)
        var found: [String?] = []
        for _ in 0..<3 {
            try await Self.checkDocumentNow(editing)
            found.append(Self.selectedText(editing))
        }
        #expect(found == ["wrdd", "qwrt", "wrdd"])
    }

    /// A misspelling below what shows, in a block mounted already, is scrolled to, as find scrolls to a match.
    @Test
    func checkDocumentNowScrollsToWhatItFinds() async throws {
        let filler = (0..<16).map { "Filler paragraph \($0) spelled right." }.joined(separator: "\n\n")
        let (editing, _) = Self.checkingDocument("\(filler)\n\nSome brwn text.\n")
        defer { editing.close() }
        let shown = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 16)]?.view.textBlock)
        #expect(!editing.list.documentVisibleRect.contains(shown.frameInList))
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "brwn")
        let found = try #require(editing.focused)
        #expect(editing.list.documentVisibleRect.contains(found.frameInList))
    }

    /// A paragraph too long to show whole shows as segments that check nothing, and can't be changed there: passed over.
    @Test
    func checkDocumentNowPassesOverParagraphsTooLongToShowWhole() async throws {
        let long = "brwn " + String(repeating: "word ", count: BlockRenderer.paragraphSegmentThreshold / 5 + 1_000)
        let (editing, _) = Self.checkingDocument("Spelled right.\n\n\(long)\n\nSome qwrt here.\n")
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "qwrt")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "qwrt")
    }

    /// With nothing a block would mark misspelled, the selection stays, and the panel shows no word.
    @Test
    func checkDocumentNowWithNothingToFindLeavesTheCaret() async throws {
        let (editing, panel) = Self.checkingDocument("All spelled right, `codde` aside.\n")
        defer { editing.close() }
        editing.place(0, 4)
        try await Self.checkDocumentNow(editing)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 4))
        #expect(panel.words == [""])
    }

    /// The person going on while the search was under way (a key typed, a click), or the file changing, drops what it
    /// finds, which would take the selection from them, or select the wrong text.
    @Test
    func checkDocumentNowDropsWhatItFindsOnceThePersonGoesOn() async throws {
        let (editing, panel) = Self.checkingDocument("Some brwn text.\n\nMore qwrt here.\n")
        defer { editing.close() }
        editing.focused?.checkSpelling(nil)
        editing.type("Well, ")
        try await Self.finished(editing.list.spelling.documentCheck)
        #expect(editing.text(0) == "Well, Some brwn text.")
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 0))
        editing.focused?.checkSpelling(nil)
        editing.place(1, 0)
        try await Self.finished(editing.list.spelling.documentCheck)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.place(0, 0)
        editing.focused?.checkSpelling(nil)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Some brwn text.\n\nMore text here.\n")))
        try await Self.finished(editing.list.spelling.documentCheck)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        // A click while a check is under way.
        editing.list.spelling.documentCheck.afterEachCheck = { editing.place(1, 0) }
        try await Self.checkDocumentNow(editing)
        editing.list.spelling.documentCheck.afterEachCheck = {}
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(panel.words.isEmpty)
        // The keyboard leaving the document (the find bar, the sidebar) while a check is under way.
        editing.list.spelling.documentCheck.afterEachCheck = { editing.window.makeFirstResponder(nil) }
        try await Self.checkDocumentNow(editing)
        editing.list.spelling.documentCheck.afterEachCheck = {}
        #expect(panel.words.isEmpty)
        // Out of its window, the list's search stops at once, and finds nothing.
        editing.place(0, 0)
        editing.focused?.checkSpelling(nil)
        let task = try #require(editing.list.spelling.documentCheck.task)
        let content = editing.window.contentView
        editing.window.contentView = nil
        #expect(editing.list.spelling.documentCheck.task == nil)
        await task.value
        #expect(panel.words.isEmpty)
        withExtendedLifetime(content) {}
    }

    /// A search in another window stops one under way: there's one panel, which the newer search's find shows, and
    /// whose Change acts on that window.
    @Test
    func aSearchElsewhereStopsOneUnderWay() async throws {
        let (first, firstPanel) = Self.checkingDocument("Some brwn text.\n")
        defer { first.close() }
        let (second, secondPanel) = Self.checkingDocument("More qwrt here.\n")
        defer { second.close() }
        first.focused?.checkSpelling(nil)
        let task = try #require(first.list.spelling.documentCheck.task)
        try await Self.checkDocumentNow(second)
        #expect(first.list.spelling.documentCheck.task == nil)
        await task.value
        #expect(firstPanel.words.isEmpty)
        #expect(first.focused?.selectedRange().length == 0)
        #expect(secondPanel.words == ["qwrt"])
    }

    /// The panel's Change replaces the word found, in the document; its Ignore ignores it in the file, with checking
    /// off too, so Find Next goes on past it.
    @Test
    func theSpellingPanelsChangeAndIgnoreReachTheDocument() async throws {
        let (editing, panel) = Self.checkingDocument("Some brwn text, qwrt and wrdd.\n", spelling: false)
        defer { editing.close() }
        try await Self.checkDocumentNow(editing)
        // The panel names its replacement, or the word it ignores, in its field.
        editing.focused?.changeSpelling(NSTextField(string: "brown"))
        #expect(editing.text(0) == "Some brown text, qwrt and wrdd.")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "qwrt")
        editing.focused?.ignoreSpelling(NSTextField(string: "qwrt"))
        #expect(editing.controller.ignoredWords.words.contains("qwrt"))
        editing.place(0, 0)
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "wrdd")
        #expect(panel.words == ["brwn", "qwrt", "wrdd"])
    }

    /// The panel's Change is a step of its own to undo, apart from what was typed in the block before.
    @Test
    func theSpellingPanelsChangeUndoesAlone() async throws {
        let (editing, _) = Self.checkingDocument("Hello.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.type(" Some brwn text.")
        try await Self.checkDocumentNow(editing)
        #expect(Self.selectedText(editing) == "brwn")
        editing.focused?.changeSpelling(NSTextField(string: "brown"))
        #expect(editing.text(0) == "Hello. Some brown text.")
        editing.list.undo()
        #expect(editing.text(0) == "Hello. Some brwn text.")
    }

    /// Show Spelling and Grammar shows the panel, and the next misspelling in it, or the one selected; the canvas, with
    /// blocks selected, sends it on as a block does.
    @Test
    func showSpellingAndGrammarFromSelectedBlocks() async throws {
        let (editing, panel) = Self.checkingDocument("Spelled right.\n\nSome brwn text and qwrt.\n")
        defer { editing.close() }
        editing.list.engine.selectBlock()
        #expect(editing.window.firstResponder === editing.list.canvas)
        editing.list.canvas.showGuessPanel(nil)
        try await Self.finished(editing.list.spelling.documentCheck)
        #expect(Self.selectedText(editing) == "brwn")
        #expect(editing.caret?.index == 1)
        editing.focused?.showGuessPanel(nil)
        try await Self.finished(editing.list.spelling.documentCheck)
        #expect(Self.selectedText(editing) == "brwn")
        #expect(panel.shown == 2)
        #expect(panel.words == ["brwn", "brwn"])
    }

    /// The panel's Learn tells no view: the next Find Next, finding the word the panel showed learned, tells every
    /// view to check what it shows again, after a search the person went on from too.
    @Test
    func findNextAfterThePanelsLearnTellsEveryView() async throws {
        let (editing, _) = Self.checkingDocument("Some brwn text and wrdd.\n")
        defer { editing.close() }
        var learned: Set<String> = []
        editing.list.spelling.documentCheck.isLearned = { learned.contains($0) }
        let notices = Notices()
        let observer = NotificationCenter.default.addObserver(forName: .learnedWordsDidChange, object: editing.list, queue: nil) { _ in
            MainActor.assumeIsolated { notices.count += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        try await Self.checkDocumentNow(editing)
        try await Self.checkDocumentNow(editing)
        #expect(notices.count == 0)
        editing.focused?.checkSpelling(nil)
        editing.place(0, 0)
        try await Self.finished(editing.list.spelling.documentCheck)
        learned.insert("wrdd")
        try await Self.checkDocumentNow(editing)
        #expect(notices.count == 1)
        try await Self.checkDocumentNow(editing)
        #expect(notices.count == 1)
    }

    /// A block's own items, and source mode's, act only while the file can change.
    @Test
    func checkDocumentNowIsOffInAReadOnlyFile() throws {
        let (editing, _) = Self.checkingDocument("Some brwn text.\n")
        defer { editing.close() }
        let item = NSMenuItem(title: "Check Document Now", action: #selector(NSText.checkSpelling(_:)), keyEquivalent: ";")
        #expect(try #require(editing.focused).validateUserInterfaceItem(item))
        editing.list.isEditable = false
        #expect(!editing.list.canvas.validateUserInterfaceItem(item))
        let controller = SourceEditorController()
        controller.load("Some brwn text.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let panelItem = NSMenuItem(title: "Show Spelling and Grammar", action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        #expect(textView.validateUserInterfaceItem(panelItem))
        textView.isEditable = false
        #expect(!textView.validateUserInterfaceItem(panelItem))
    }
}

/// Source mode's Check Document Now.
extension EditorWindowTests {
    /// Source mode finds the next misspelling in prose, which alone it marks, past those in code and a link, and around
    /// to its first; with none in prose, the selection stays.
    @Test
    func sourceModesCheckDocumentNowFindsProseOnly() async throws {
        let source = try CheckingSource("A `codde` and [linnk](https://x.y) and brwn.\n\n```\nlet wrnog = 1\n```\n\nSome qwrt.\n")
        defer { source.host.close() }
        let (controller, textView, panel) = (source.controller, source.textView, source.panel)
        let selected = { (textView.string as NSString).substring(with: textView.selectedRange()) }
        for word in ["brwn", "qwrt", "brwn"] {
            textView.checkSpelling(nil)
            try await Self.finished(textView.documentCheck)
            #expect(selected() == word)
        }
        controller.load("Only `codde` here.\n")
        textView.setSelectedRange(NSRange(location: 18, length: 0))
        // An input method's composition lands first, rather than being read as typed and left marked.
        textView.setMarkedText("!", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.hasMarkedText())
        textView.checkSpelling(nil)
        #expect(!textView.hasMarkedText())
        try await Self.finished(textView.documentCheck)
        #expect(textView.selectedRange() == NSRange(location: 19, length: 0))
        #expect(textView.string == "Only `codde` here.!\n")
        #expect(panel.words == ["brwn", "qwrt", "brwn", ""])
    }

    /// A line far longer than a run is checked a run at a time, cut at spaces, so every word is found whole.
    @Test
    func sourceModeChecksALongLineARunAtATime() async throws {
        let line = (0..<40).map { $0 == 25 ? "qwrt" : "word\($0 % 10 == 0 ? "" : "s")" }.joined(separator: " ")
        let source = try CheckingSource("Some brwn text.\n\n\(line)\n")
        defer { source.host.close() }
        let textView = source.textView
        textView.documentCheck.chunkLength = 32
        let selected = { (textView.string as NSString).substring(with: textView.selectedRange()) }
        for word in ["brwn", "qwrt", "brwn"] {
            textView.checkSpelling(nil)
            try await Self.finished(textView.documentCheck)
            #expect(selected() == word)
        }
    }

    /// From deep in a line far longer than a run, on to its end and around from its start.
    @Test
    func sourceModeChecksOnFromDeepInALongLine() async throws {
        let words = (0..<1_600).map { $0 == 100 ? "qwrt" : $0 == 1_400 ? "wrdd" : "words" }
        let source = try CheckingSource(words.joined(separator: " ") + "\n")
        defer { source.host.close() }
        let textView = source.textView
        textView.documentCheck.chunkLength = 1_024
        textView.setSelectedRange(NSRange(location: 6_000, length: 0))
        let selected = { (textView.string as NSString).substring(with: textView.selectedRange()) }
        for word in ["wrdd", "qwrt", "wrdd"] {
            textView.checkSpelling(nil)
            try await Self.finished(textView.documentCheck)
            #expect(selected() == word)
        }
    }

    /// The search stops as the view leaves its window (⌘/, another file), and finds nothing; and drops what it finds
    /// once the selection moves.
    @Test
    func sourceModesSearchStopsAsItsViewGoes() async throws {
        let source = try CheckingSource("Some brwn text.\n")
        defer { source.host.close() }
        let textView = source.textView
        textView.checkSpelling(nil)
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        try await Self.finished(textView.documentCheck)
        #expect(textView.selectedRange() == NSRange(location: 2, length: 0))
        source.host.makeFirstResponder(textView)
        textView.documentCheck.afterEachCheck = { source.host.makeFirstResponder(nil) }
        textView.checkSpelling(nil)
        try await Self.finished(textView.documentCheck)
        textView.documentCheck.afterEachCheck = {}
        #expect(textView.selectedRange() == NSRange(location: 2, length: 0))
        textView.checkSpelling(nil)
        let task = try #require(textView.documentCheck.task)
        let content = source.host.contentView
        source.host.contentView = nil
        #expect(textView.documentCheck.task == nil)
        await task.value
        withExtendedLifetime(content) {}
        #expect(textView.selectedRange().length == 0)
        #expect(source.panel.words.isEmpty)
    }

    /// A misspelled word counts only all in prose, a phrase grammar flags too, which the panel's Change would otherwise
    /// make plain text; a table row's cells are checked each as a paragraph, as its view shows them; each of a sentence's
    /// grammar details is a phrase of its own.
    @Test
    func onlyRunsAllInProseCount() {
        let document = MarkdownParser.parse(SourceBuffer("They was `here` now.\n\n| a b | c |\n| - | - |\n\nThen some words and `wrnog` now.\n"))
        let text = DocumentSpellingText(text: DocumentText(document), segmented: []) { true }
        #expect(!text.marks(NSRange(location: 5, length: 9)))
        #expect(!text.marks(NSRange(location: 9, length: 4)))
        #expect(text.marks(NSRange(location: 0, length: 8)))
        #expect(!text.marks(NSRange(location: 14, length: 8)))
        // Read for each block in turn.
        #expect(!text.marks(NSRange(location: 46, length: 5)))
        #expect(text.marks(NSRange(location: 26, length: 4)))
        #expect(text.chunk(from: 0, length: 100, upTo: text.length).text == "They was here now.\na b\nc\n\nThen some words and wrnog now.\n")
        let result = NSTextCheckingResult.grammarCheckingResult(range: NSRange(location: 4, length: 10), details: [
            [NSGrammarRange: NSValue(range: NSRange(location: 6, length: 2)), NSGrammarCorrections: ["were"]],
            [NSGrammarRange: NSValue(range: NSRange(location: 0, length: 4))]
        ])
        let found = SpellingSearch.Result.results(of: [result])
        #expect(found.map(\.range) == [NSRange(location: 4, length: 4), NSRange(location: 10, length: 2)])
        #expect(found.map(\.grammar?.sentence) == [NSRange(location: 4, length: 10), NSRange(location: 4, length: 10)])
        #expect(found.map(\.grammar?.phrase.range) == [NSRange(location: 0, length: 4), NSRange(location: 6, length: 2)])
        #expect(found.last?.grammar?.phrase.corrections == ["were"])
    }

    /// A block the parser measured short of its text is read cut there: the start of a word cut isn't the word.
    @Test
    func aWordCutWhereABlockIsMeasuredShortDoesntCount() {
        func measured(short: Int) -> DocumentSpellingText {
            var document = MarkdownParser.parse(SourceBuffer("Some text correctly.\n"))
            var leaf = document.leaves[0]
            leaf.summary.displayLength -= short
            document.leaves[0] = leaf
            return DocumentSpellingText(text: DocumentText(document), segmented: []) { true }
        }
        let cut = measured(short: 4)
        #expect(cut.marks(NSRange(location: 0, length: 4)))
        #expect(!cut.marks(NSRange(location: 10, length: 6)))
        #expect(measured(short: 11).marks(NSRange(location: 5, length: 4)))
        #expect(measured(short: 0).marks(NSRange(location: 10, length: 9)))
    }
}

/// Source mode's text, hosted, its spelling panel a stand-in.
@MainActor
private struct CheckingSource {
    let controller = SourceEditorController()
    let host: NSWindow
    let textView: SourceTextView
    let panel = PanelRecord()

    init(_ markdown: String) throws {
        controller.load(markdown)
        host = EditorWindowTests.host(controller)
        textView = try #require(controller.textView)
        textView.documentCheck.panel = panel.panel
    }
}

/// What a search showed in the spelling panel (`SpellingPanel`), standing in for AppKit's.
@MainActor
private final class PanelRecord {
    var words: [String] = []
    var shown = 0

    var panel: SpellingPanel {
        SpellingPanel(
            show: { [weak self] in self?.shown += 1 },
            showWord: { [weak self] in self?.words.append($0) },
            showGrammar: { [weak self] sentence, _ in self?.words.append(sentence) }
        )
    }
}

@MainActor
private final class Notices {
    var count = 0
}
