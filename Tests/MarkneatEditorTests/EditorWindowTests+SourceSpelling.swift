import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
import MarkneatEditorCore
import MarkneatTestSupport

/// Spelling in source mode, as in the rendered view: prose alone, and the file's ignored words, both ways.
extension EditorWindowTests {
    /// Misspelled words in code, a fence, a link's text or destination, or an HTML tag aren't marked; those in a heading
    /// or a list item are, and grammar's phrases are on their prose alone.
    @Test
    func sourceModeMarksProseOnly() throws {
        let controller = SourceEditorController()
        controller.load("""
        # A headng

        - Some brwn text, `codde` and [linnk](https://exampel.com), a speling`run`.

        ```
        let wrnog = 1
        ```

        <span title="htmll">Text</span>

        A [`codde` lnnk](https://x.y) here.

        """)
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let text = textView.string as NSString
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        for word in ["headng", "brwn", "codde", "linnk", "exampel", "speling", "wrnog", "htmll", "lnnk"] {
            textView.setSpellingState(spelling, range: text.range(of: word))
        }
        // A word the checker read as one with the code its letters run on into.
        textView.setSpellingState(spelling, range: text.range(of: "speling`run"))
        #expect(Self.sourceMarks(in: textView, .spelling) == ["headng", "brwn", "speling"])
        let grammar = NSAttributedString.SpellingState.grammar.rawValue
        textView.setSpellingState(grammar, range: text.range(of: "text, `codde` and"))
        #expect(Self.sourceMarks(in: textView, .grammar) == ["text, ", " and"])
    }

    /// AppKit's own check marks prose alone too.
    @Test
    func sourceModesOwnCheckMarksProseOnly() async throws {
        let controller = SourceEditorController()
        controller.load("Some brwn text, `codde` and [linnk](https://x.y).\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let marks = SpellingMarks()
        textView.delegate = marks
        textView.isContinuousSpellCheckingEnabled = true
        host.makeFirstResponder(textView)
        textView.checkTextInDocument(nil)
        try await waitUntil { !marks.words.isEmpty }
        #expect(marks.words == ["brwn"])
        #expect(Self.sourceMarks(in: textView, .spelling) == ["brwn"])
    }

    /// The line read last is read again after an edit, even one that leaves its range as it was.
    @Test
    func sourceModeReadsALineAgainAfterAnEdit() throws {
        let controller = SourceEditorController()
        controller.load("Some xbrwnx text.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        let word = NSRange(location: 6, length: 4)
        textView.setSpellingState(spelling, range: word)
        #expect(Self.sourceMarks(in: textView, .spelling) == ["brwn"])
        // Made code, the line as long as it was.
        textView.insertText("`", replacementRange: NSRange(location: 5, length: 1))
        textView.insertText("`", replacementRange: NSRange(location: 10, length: 1))
        textView.setSpellingState(0, range: NSRange(location: 0, length: (textView.string as NSString).length))
        textView.setSpellingState(spelling, range: word)
        #expect(Self.sourceMarks(in: textView, .spelling).isEmpty)
    }

    /// What an edit makes code loses its marks as it's colored, which AppKit keeps (it keeps the marks it finds already
    /// there): a fence typed above, or backticks around words on their own line. Made prose again, it's checked again.
    @Test
    func sourceModeTakesMarksOffWhatAnEditMakesCode() async throws {
        let checking = try await SourceChecking("Some brwn text.\n")
        defer { checking.host.close() }
        let (textView, marks) = (checking.textView, checking.marks)
        textView.insertText("```\n", replacementRange: NSRange(location: 0, length: 0))
        textView.viewWillDraw()
        #expect(Self.sourceMarks(in: textView, .spelling).isEmpty)
        textView.insertText("", replacementRange: NSRange(location: 0, length: 4))
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count >= 2 }
        #expect(Self.sourceMarks(in: textView, .spelling) == ["brwn"])
        textView.insertText("`", replacementRange: NSRange(location: 14, length: 0))
        textView.insertText("`", replacementRange: NSRange(location: 0, length: 0))
        textView.viewWillDraw()
        #expect(Self.sourceMarks(in: textView, .spelling).isEmpty)
    }

    /// A mark on what an edit makes code comes off as the text is colored, with checking off too; and Correct Spelling
    /// Automatically stays off, as it would correct code.
    @Test
    func sourceModeKeepsCodeUnmarkedWithCheckingOff() throws {
        let controller = SourceEditorController()
        controller.load("Some brwn text.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        textView.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: NSRange(location: 5, length: 4))
        #expect(Self.sourceMarks(in: textView, .spelling) == ["brwn"])
        textView.insertText("```\n", replacementRange: NSRange(location: 0, length: 0))
        textView.viewWillDraw()
        #expect(Self.sourceMarks(in: textView, .spelling).isEmpty)
        let correcting = NSMenuItem(title: "", action: #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)), keyEquivalent: "")
        correcting.state = .on
        #expect(!textView.validateUserInterfaceItem(correcting))
        #expect(correcting.state == .off)
    }

    /// A check of what's shown again, for a word learned elsewhere, changes spelling's marks alone: grammar's stay as
    /// AppKit drew them (macOS 27's proofreading underline is a state of its own), a misspelled word in one marked both.
    @Test
    func sourceModesRecheckKeepsGrammarMarks() async throws {
        let checking = try await SourceChecking("They was brwn here.\n")
        defer { checking.host.close() }
        let (textView, marks) = (checking.textView, checking.marks)
        let proofread = 130
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        textView.setSpellingState(proofread, range: NSRange(location: 0, length: 13))
        textView.setSpellingState(proofread | spelling, range: NSRange(location: 9, length: 4))
        // Marked once by AppKit's check, once as set here, and once by the check again.
        NotificationCenter.default.post(name: .learnedWordsDidChange, object: nil)
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == 3 }
        let layoutManager = try #require(textView.layoutManager)
        func state(at index: Int) -> Int? {
            layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index, effectiveRange: nil) as? Int
        }
        #expect(state(at: 0) == proofread)
        #expect(state(at: 10) == proofread | spelling)
        #expect(state(at: 15) == nil)
    }

    /// A check of what's shown that an edit overtook isn't shown: its marks would land where the text was.
    @Test
    func sourceModeDropsACheckAnEditOvertook() async throws {
        let checking = try await SourceChecking("Some brwn text.\n")
        defer { checking.host.close() }
        let (textView, marks) = (checking.textView, checking.marks)
        NotificationCenter.default.post(name: .learnedWordsDidChange, object: nil)
        textView.insertText("Wrdd ", replacementRange: NSRange(location: 0, length: 0))
        // AppKit's own check of the edit, which lands once the one before it has.
        try await waitUntil { marks.words.contains("Wrdd") }
        #expect(Set(marks.words) == ["brwn", "Wrdd"])
        #expect(Self.sourceMarks(in: textView, .spelling) == ["Wrdd", "brwn"])
    }

    /// A word learned or unlearned in another view is checked again in what source mode shows; one learned in source
    /// mode's own context menu tells the others.
    @Test
    func sourceModeFollowsWordsLearnedElsewhere() async throws {
        let checking = try await SourceChecking("Some brwn text.\n")
        defer { checking.host.close() }
        let (textView, marks) = (checking.textView, checking.marks)
        NotificationCenter.default.post(name: .learnedWordsDidChange, object: nil)
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == 2 }
        // In another app, which takes the keyboard from the window. The marks stay until the check replaces them.
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: checking.host)
        #expect(Self.sourceMarks(in: textView, .spelling) == ["brwn"])
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == 3 }
        // The word noted is the one under the pointer, at the right of its last letter too.
        textView.willOpenMenu(NSMenu(), with: try Self.rightClick(atRightOf: 8, in: textView))
        #expect(textView.wordInMenu?.word == "brwn")
        let notices = Notices()
        let observer = NotificationCenter.default.addObserver(forName: .learnedWordsDidChange, object: textView, queue: nil) { _ in
            MainActor.assumeIsolated { notices.count += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        // As Learn Spelling leaves it, without learning anything: the word noted as unlearned reads as learned now.
        textView.wordInMenu = ("brwn", !NSSpellChecker.shared.hasLearnedWord("brwn"))
        textView.didCloseMenu(NSMenu(), with: nil)
        try await waitUntil { notices.count == 1 }
    }

    /// Source mode's view takes the file's ignored words, and the file takes up a word ignored there, from the spelling
    /// panel or the context menu: the rendered view's blocks check by the same words.
    @Test
    func sourceModeSharesTheFilesIgnoredWords() async throws {
        let controller = SourceEditorController()
        controller.ignoredWords.words.append("brwn")
        controller.load("Some brwn and wrdd or tpyo.\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let tag = textView.spellCheckerDocumentTag
        #expect(Set(NSSpellChecker.shared.ignoredWords(inSpellDocumentWithTag: tag) ?? []) == ["Markneat", "brwn"])
        // The spelling panel's Ignore, which names the word in its field.
        textView.ignoreSpelling(NSTextField(string: "wrdd"))
        #expect(controller.ignoredWords.words == ["Markneat", "brwn", "wrdd"])
        // The context menu's, which runs once the menu has closed.
        textView.didCloseMenu(NSMenu(), with: nil)
        NSSpellChecker.shared.ignoreWord("tpyo", inSpellDocumentWithTag: tag)
        try await waitUntil { controller.ignoredWords.words.contains("tpyo") }
        // Words given to a file's controller go to its view.
        let words = IgnoredWords()
        controller.ignoredWords = words
        #expect(NSSpellChecker.shared.ignoredWords(inSpellDocumentWithTag: tag) == ["Markneat"])
    }

    /// A right-click just inside the right edge of character `index` of `view`'s text.
    static func rightClick(atRightOf index: Int, in view: NSTextView) throws -> NSEvent {
        let layoutManager = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let point = NSPoint(x: rect.maxX - 1 + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
        return try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// The runs of `view`'s text marked `state`.
    private static func sourceMarks(in view: NSTextView, _ state: NSAttributedString.SpellingState) -> [String] {
        guard let layoutManager = view.layoutManager else {
            return []
        }
        var runs: [String] = []
        var index = 0
        while index < view.string.utf16.count {
            var range = NSRange()
            if let value = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index, effectiveRange: &range) as? Int,
               value & state.rawValue != 0 {
                runs.append((view.string as NSString).substring(with: range))
            }
            index = max(NSMaxRange(range), index + 1)
        }
        return runs
    }
}

/// How many notices came, observably.
@MainActor
@Observable
private final class Notices {
    var count = 0
}

/// Markdown in source mode checking spelling as AppKit does, its marks shown and recorded.
@MainActor
private struct SourceChecking {
    let controller = SourceEditorController()
    let host: NSWindow
    let textView: SourceTextView
    let marks = SpellingMarks()

    init(_ markdown: String) async throws {
        controller.load(markdown)
        host = EditorWindowTests.host(controller)
        textView = try #require(controller.textView)
        textView.delegate = marks
        textView.isContinuousSpellCheckingEnabled = true
        host.makeFirstResponder(textView)
        textView.checkTextInDocument(nil)
        try await waitUntil { [marks] in !marks.words.isEmpty }
    }
}
