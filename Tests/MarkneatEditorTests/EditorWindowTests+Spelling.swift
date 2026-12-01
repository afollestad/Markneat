import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor

/// Spelling as the person types: checked in prose alone, with one list of ignored words per file, its toggles the app's
/// settings, a correction reaching the document, and an ignored word every block.
extension EditorWindowTests {
    /// `markdown` in a list checking spelling, each prose block's marks recorded as they're set: the list's check in a
    /// block without the keyboard, AppKit's in the one with it.
    private static func checking(_ markdown: String) -> (Editing, SpellingMarks) {
        let editing = Editing(markdown)
        let marks = SpellingMarks()
        for block in editing.list.mounted.values {
            block.view.delegate = marks
        }
        editing.list.checkText(spelling: true, grammar: false)
        return (editing, marks)
    }

    private static func view(_ leaf: Int, _ editing: Editing) throws -> TextBlockView {
        try #require(editing.list.mounted[editing.list.index.firstItem(ofLeaf: leaf)]?.view)
    }

    /// The words `view` shows marked misspelled.
    private static func misspelled(in view: TextBlockView) -> [String] {
        marked(in: view, .spelling)
    }

    /// The runs of `view`'s text marked `state`.
    private static func marked(in view: TextBlockView, _ state: NSAttributedString.SpellingState) -> [String] {
        guard let layoutManager = view.layoutManager else {
            return []
        }
        var words: [String] = []
        var index = 0
        while index < view.string.utf16.count {
            var range = NSRange()
            if let value = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index, effectiveRange: &range) as? Int,
               value & state.rawValue != 0 {
                words.append((view.string as NSString).substring(with: range))
            }
            index = max(NSMaxRange(range), index + 1)
        }
        return words
    }

    /// A right-click on leaf `leaf`'s text at `offset`, for its block's context menu.
    private static func rightClick(_ leaf: Int, _ offset: Int, _ editing: Editing) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: try editing.point(leaf, offset), modifierFlags: [], timestamp: 0,
            windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// Paragraphs, headings, and table cells are checked; code, a link, and a word whose letters run on into code aren't.
    @Test
    func onlyProseIsChecked() async throws {
        let (editing, marks) = Self.checking("""
        # A headng

        Some brwn text, `codde` and [linnk](https://exampel.com), a speling`run` and more.

        ```
        let wrnog = 1
        ```

        | one tablle | two |
        | - | - |

        """)
        defer { editing.close() }
        try await waitUntil { Set(["headng", "brwn", "tablle"]).isSubset(of: marks.words) }
        #expect(Self.misspelled(in: try Self.view(0, editing)) == ["headng"])
        #expect(Self.misspelled(in: try Self.view(1, editing)) == ["brwn"])
        #expect(Self.misspelled(in: try Self.view(3, editing)) == ["tablle"])
        let code = try Self.view(2, editing)
        #expect(!code.isContinuousSpellCheckingEnabled)
        #expect(Self.misspelled(in: code).isEmpty)
        // AppKit's own check of a block without the keyboard, which clears the block's marks first, is the list's to make.
        let heading = try Self.view(0, editing)
        heading.setSpellingState(0, range: NSRange(location: 0, length: heading.string.utf16.count))
        #expect(Self.misspelled(in: heading) == ["headng"])
        editing.list.checkText(spelling: false, grammar: false)
        #expect(editing.list.mounted.values.allSatisfy { Self.misspelled(in: $0.view).isEmpty })
    }

    @Test
    func aReadOnlyFileIsntChecked() throws {
        let editing = Editing("Some brwn text.\n")
        defer { editing.close() }
        editing.list.isEditable = false
        editing.list.checkText(spelling: true, grammar: true)
        let view = try Self.view(0, editing)
        #expect(!view.isContinuousSpellCheckingEnabled && !view.isGrammarCheckingEnabled)
        editing.list.isEditable = true
        #expect(try Self.view(0, editing).isContinuousSpellCheckingEnabled)
    }

    /// A phrase grammar flags across code is marked on its prose alone.
    @Test
    func grammarMarksLeaveCodeOut() throws {
        let editing = Editing("They was `here` today.\n")
        defer { editing.close() }
        let view = try Self.view(0, editing)
        let grammar = NSAttributedString.SpellingState.grammar.rawValue
        view.showSpelling([SpellingMark(range: NSRange(location: 0, length: view.string.utf16.count), state: grammar)])
        #expect(Self.marked(in: view, .grammar) == ["They was ", " today."])
    }

    /// Ignore Spelling, as a block's context menu runs it: noted as the menu opens, run once it has closed.
    private static func ignore(_ leaf: Int, _ offset: Int, _ editing: Editing) throws {
        let view = try Self.view(leaf, editing)
        let event = try Self.rightClick(leaf, offset, editing)
        let menu = try #require(view.menu(for: event))
        view.willOpenMenu(menu, with: event)
        let ignore = try #require(menu.items.firstIndex { $0.title == "Ignore Spelling" })
        view.didCloseMenu(menu, with: event)
        menu.performActionForItem(at: ignore)
    }

    /// A word ignored in one file isn't in another, which the same views show next, the same text too.
    @Test
    func ignoredWordsStayWithTheirFile() async throws {
        let text = "Some brwn text and parrgraph.\n"
        let (editing, marks) = Self.checking(text)
        defer { editing.close() }
        try await waitUntil { marks.words.contains("brwn") }
        try Self.ignore(0, 6, editing)
        // Checked again, without the word.
        try await waitUntil { marks.words.filter { $0 == "parrgraph" }.count == 2 }
        try #require(editing.controller.ignoredWords == ["brwn"])
        let other = EditorController()
        other.attach(editing.list)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer(text)), keepingPlace: false)
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == 2 }
        #expect(Self.misspelled(in: try Self.view(0, editing)) == ["brwn", "parrgraph"])
    }

    /// In the block with the keyboard, AppKit's marks leave code and links out too.
    @Test
    func theBlockBeingTypedInMarksProseOnly() throws {
        let editing = Editing("Some brwn and `codde` or [linnk](https://x.y) here.\n")
        defer { editing.close() }
        editing.list.checkText(spelling: true, grammar: false)
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        for word in ["brwn", "codde", "linnk"] {
            view.setSpellingState(spelling, range: (view.string as NSString).range(of: word))
        }
        #expect(Self.misspelled(in: view) == ["brwn"])
    }

    /// A block shown after a word was ignored, in a view new to the file, ignores it too.
    @Test
    func anIgnoredWordStaysIgnoredInBlocksShownLater() async throws {
        let (editing, marks) = Self.checking("Some brwn text and wrdd.\n")
        defer { editing.close() }
        try await waitUntil { marks.words.contains("brwn") }
        try Self.ignore(0, 6, editing)
        try await waitUntil { marks.words.filter { $0 == "wrdd" }.count == 2 }
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Some brwn text and wrdd.\n\nMore brwn and parrgraph.\n")))
        let added = try Self.view(1, editing)
        if added.delegate == nil {
            added.delegate = marks
        }
        try await waitUntil { marks.words.contains("parrgraph") }
        #expect(Self.misspelled(in: added) == ["parrgraph"])
    }

    /// Blocks shown before another file's controller is attached take that file's ignored words as it is.
    @Test
    func blocksShownBeforeTheirFileTakeItsIgnoredWords() async throws {
        let (editing, marks) = Self.checking("Some brwn text and wrdd.\n")
        defer { editing.close() }
        try await waitUntil { marks.words.contains("brwn") && marks.words.contains("wrdd") }
        let file = EditorController()
        file.ignoredWords = ["brwn"]
        file.attach(editing.list)
        try await waitUntil { marks.words.filter { $0 == "wrdd" }.count == 2 }
        #expect(Self.misspelled(in: try Self.view(0, editing)) == ["wrdd"])
    }

    /// A misspelled word typed at a block's end is marked once the caret leaves, from a check of the same text another
    /// block already had, or from its own.
    @Test(arguments: ["Some text brwn", "Other text"])
    func aWordTypedLastIsMarkedAsTheCaretLeaves(other: String) async throws {
        let (editing, marks) = Self.checking("Some text\n\n\(other)\n")
        defer { editing.close() }
        if other.hasSuffix("brwn") {
            try await waitUntil { marks.words.contains("brwn") }
        }
        editing.place(0, 9)
        editing.type(" brwn")
        editing.place(1, 0)
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == (other.hasSuffix("brwn") ? 2 : 1) }
        #expect(Self.misspelled(in: try Self.view(0, editing)) == ["brwn"])
    }

    /// A block's context menu's Spelling and Grammar toggles turn checking over in every prose block, show the list's
    /// state, and reach the app's settings; correcting automatically stays off.
    @Test
    func spellingTogglesTurnEveryBlockOver() throws {
        let editing = Editing("Text.\n\n```\ncode\n```\n")
        defer { editing.close() }
        var spelling: [Bool] = []
        var grammar: [Bool] = []
        editing.controller.onSpellingChange = { spelling.append($0) }
        editing.controller.onGrammarChange = { grammar.append($0) }
        editing.list.checkText(spelling: true, grammar: false)
        let text = try Self.view(0, editing)
        let code = try Self.view(1, editing)
        func state(_ action: Selector, in view: NSUserInterfaceValidations) -> (Bool, NSControl.StateValue) {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            return (view.validateUserInterfaceItem(item), item.state)
        }
        let toggleSpelling = #selector(NSTextView.toggleContinuousSpellChecking(_:))
        #expect(state(toggleSpelling, in: code) == (true, .on))

        code.toggleContinuousSpellChecking(nil)
        #expect(spelling == [false])
        #expect(!text.isContinuousSpellCheckingEnabled)
        #expect(state(toggleSpelling, in: text) == (true, .off))
        text.toggleContinuousSpellChecking(nil)
        #expect(spelling == [false, true])
        #expect(text.isContinuousSpellCheckingEnabled && !code.isContinuousSpellCheckingEnabled)

        text.toggleGrammarChecking(nil)
        #expect(grammar == [true])
        #expect(text.isGrammarCheckingEnabled && !code.isGrammarCheckingEnabled)
        #expect(state(#selector(NSTextView.toggleGrammarChecking(_:)), in: code) == (true, .on))
        #expect(!state(#selector(NSTextView.toggleAutomaticSpellingCorrection(_:)), in: text).0)
    }

    /// A guess chosen from a misspelled word's context menu replaces it in the document.
    @Test
    func aGuessFromTheContextMenuReachesTheDocument() async throws {
        let (editing, marks) = Self.checking("Some brwn text.\n")
        defer { editing.close() }
        try await waitUntil { marks.words.contains("brwn") }
        let view = try Self.view(0, editing)
        let word = NSRange(location: 5, length: 4)
        let guess = try #require(NSSpellChecker.shared.guesses(
            forWordRange: word, in: view.string, language: nil, inSpellDocumentWithTag: view.spellCheckerDocumentTag
        )?.first)
        let menu = try #require(view.menu(for: try Self.rightClick(0, 6, editing)))
        let item = try #require(menu.items.firstIndex { $0.title == guess })
        menu.performActionForItem(at: item)
        #expect(editing.text(0) == "Some \(guess) text.")
    }

    /// Ignore Spelling in one block's context menu unmarks the word in the others too.
    @Test
    func anIgnoredWordIsUnmarkedInEveryBlock() async throws {
        let (editing, marks) = Self.checking("Some brwn text and wrdd.\n\nMore brwn and parrgraph.\n")
        defer { editing.close() }
        try await waitUntil { marks.words.filter { $0 == "brwn" }.count == 2 && marks.words.contains("parrgraph") }
        try Self.ignore(0, 6, editing)
        // Both blocks are checked again, marking their other words anew.
        try await waitUntil { marks.words.filter { $0 == "parrgraph" || $0 == "wrdd" }.count == 4 }
        #expect(Self.misspelled(in: try Self.view(0, editing)) == ["wrdd"])
        #expect(Self.misspelled(in: try Self.view(1, editing)) == ["parrgraph"])
        #expect(editing.controller.ignoredWords == ["brwn"])
    }
}

/// The words marked in the views it's the delegate of, observably: AppKit asks as it marks, and so does the list's check.
@MainActor
@Observable
final class SpellingMarks: NSObject, NSTextViewDelegate {
    private(set) var words: [String] = []

    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range affectedCharRange: NSRange) -> Int {
        if value != 0 {
            words.append((textView.string as NSString).substring(with: affectedCharRange))
        }
        return value
    }
}
