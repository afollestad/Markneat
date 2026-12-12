import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// An input method's composition, once committed, is typed text: bare links follow it as they follow keys typed,
/// Markdown it closes converts, and a link card a click showed goes as it begins, as for a key.
extension EditorWindowTests {
    private static let nowhere = NSRange(location: NSNotFound, length: 0)

    /// Composed over a selection, text replaces it as keys typed over it do: a bare link selected whole goes, rather
    /// than linking what's composed, and one whose end the selection took stays cut short, rather than taking it in.
    @Test(arguments: [
        ("See https://x.example now\n", 4..<21, "あ", false, "See あ now\n"),
        ("See https://x.example now\n", 4..<21, "漢字", false, "See 漢字 now\n"),
        ("See https://x.example now\n", 4..<21, "漢字", true, "See 漢字 now\n"),
        ("See https://x.example now\n", 4..<21, "https://y.example", false, "See https://y.example now\n"),
        ("See https://example.com now\n", 20..<27, "org", false, "See [https://example.](https://example.com)org\n"),
        ("See https://example.com now\n", 20..<27, "org", true, "See [https://example.](https://example.com)org\n")
    ])
    func aCompositionOverASelectionReplacesItAsTypingDoes(
        markdown: String,
        selected: Range<Int>,
        composed: String,
        unmarking: Bool,
        expected: String
    ) throws {
        let typing = Editing(markdown)
        defer { typing.close() }
        typing.place(0, 0)
        typing.focused?.setSelectedRange(NSRange(location: selected.lowerBound, length: selected.count))
        for character in composed {
            typing.type(String(character))
        }

        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: selected.lowerBound, length: selected.count))
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        if unmarking {
            editing.list.commitMarkedText()
        } else {
            view.insertText(composed, replacementRange: Self.nowhere)
        }
        #expect(editing.markdown == expected)
        #expect(editing.markdown == typing.markdown)
    }

    /// Emptied and taken up again in one turn (a reconversion's steps), a composition still replaces what it began over.
    @Test
    func aCompositionTakenUpAgainReplacesWhatItBeganOver() throws {
        let editing = Editing("See https://x.example now\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 4, length: 17))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("あ", replacementRange: Self.nowhere)
        #expect(editing.markdown == "See あ now\n")
    }

    /// An edit after a composition's commit isn't composed, nor counted as one: over a selection from a cell's bare
    /// link across into the next cell (the cells kept, `spliceCells`), text put in whole keeps the link, and a key drops
    /// it, as after a key typed.
    @Test(arguments: [
        ("hello world", "| [hello world](https://x.example) | あ |\n| - | - |\n"),
        ("x", "| x | あ |\n| - | - |\n")
    ])
    func anEditAfterACompositionIsntComposed(typed: String, expected: String) throws {
        let editing = Editing("| https://x.example | b |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        let view = try #require(editing.focused)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("あ", replacementRange: Self.nowhere)
        try #require(editing.focused).setSelectedRange(NSRange(location: 0, length: 19))
        editing.type(typed)
        #expect(editing.markdown == expected)
    }

    /// A delimiter or punctuation an input method commits closes the Markdown before it, as typed directly: Kotoeri's
    /// `。` after `_so_`, alone or with more composed after it (its live conversion), a `*` it composed, each of several
    /// in one commit, or what a dead key commits with the character after it.
    @Test(arguments: [
        (" _so_", "。", "Say so。", [InlineSpan(4..<6, .emphasis(.underscore))]),
        (" _so_", "。か", "Say so。か", [InlineSpan(4..<6, .emphasis(.underscore))]),
        (" _so_", "。*x*、", "Say so。*x*、", [InlineSpan(4..<6, .emphasis(.underscore))]),
        (" *so", "*", "Say so", [InlineSpan(4..<6, .emphasis(.asterisk))]),
        (" *so", "*です", "Say soです", [InlineSpan(4..<6, .emphasis(.asterisk))]),
        (" *s", "o*", "Say so", [InlineSpan(4..<6, .emphasis(.asterisk))]),
        (" ~~so~", "~", "Say so", [InlineSpan(4..<6, .strikethrough(.tilde(count: 2)))]),
        (" **it _so_", "。**", "Say it so。", [InlineSpan(4..<10, .strong(.asterisk)), InlineSpan(7..<9, .emphasis(.underscore))]),
        (" `so", "`.", "Say so.", [InlineSpan(4..<6, .code(backticks: 1))]),
        (" _Bob_", "'s", "Say Bob's", [InlineSpan(4..<7, .emphasis(.underscore))])
    ])
    func aCompositionClosesTheMarkdownItEnds(typed: String, composed: String, text: String, spans: [InlineSpan]) throws {
        try closes(typed: typed, composed: composed, text: text, spans: spans)
    }

    /// A run repeating a commit's first character closes Markdown as typed keys do: the first waits while the delimiter
    /// is still being typed (`**`), the second closes it.
    @Test(arguments: [
        (" **so", "**です", "Say soです", [InlineSpan(4..<6, .strong(.asterisk))]),
        (" ~~so", "~~、か", "Say so、か", [InlineSpan(4..<6, .strikethrough(.tilde(count: 2)))])
    ])
    func aCompositionsLeadingRunClosesTheMarkdownItEnds(typed: String, composed: String, text: String, spans: [InlineSpan]) throws {
        try closes(typed: typed, composed: composed, text: text, spans: spans)
    }

    /// Types `typed` after `Say`, then composes and commits `composed`: `text` with `spans`, the caret after it in the
    /// same view, and an undo step for each span putting the Markdown back.
    private func closes(typed: String, composed: String, text: String, spans: [InlineSpan]) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for character in typed {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == text)
        #expect(content.spans == spans)
        #expect(editing.focused === view)
        #expect(editing.caret == DocumentPosition(index: 0, offset: (text as NSString).length))
        // Undone, the Markdown is back as typed, a step for each.
        for _ in spans {
            editing.controller.undoManager.undo()
        }
        #expect(editing.text(0) == "Say" + typed + composed)
    }

    /// Markdown a commit holds whole is a candidate as the input method gave it (a kaomoji picked), not Markdown typed:
    /// past its first character (and a run repeating it), only its last closes anything, as a key typed.
    @Test(arguments: ["(*^o^*)", "(*´ω`*)", "*a*、*b", "[a](u)、か", "![a](u)、か", "_a_、か", "~~a~~、か", "`a`、か"])
    func aCommitKeepsMarkdownItHoldsWhole(composed: String) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.type(" ")
        let view = try #require(editing.focused)
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "Say " + composed)
        #expect(content.spans.isEmpty)
    }

    /// Composed amid text, a commit closing Markdown before more it holds leaves the caret after the commit, not at the
    /// paragraph's or the row's end, the next composition going there too.
    @Test(arguments: [
        ("Say now\n", 3, "Say _so_。か now\n"),
        ("| a | b |\n| - | - |\n", 1, "| a _so_。か | b |\n| - | - |\n")
    ])
    func aCompositionAmidTextLeavesTheCaretAfterIt(markdown: String, at offset: Int, expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        try #require(editing.focused).setSelectedRange(NSRange(location: offset, length: 0))
        for character in " _so_" {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText("。か", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.nowhere)
        view.insertText("。か", replacementRange: Self.nowhere)
        #expect(editing.markdown == expected)
        // After `か`: the shown text before the caret is what was there, then ` so。か`.
        #expect(editing.focused?.selectedRange() == NSRange(location: offset + 5, length: 0))
    }

    /// A candidate picked after another of its kind (a kaomoji twice in a paragraph) pairs with nothing the first left:
    /// past a commit's first character (and a run repeating it), only its last closes Markdown.
    @Test(arguments: ["(*´ω`*)", "(*'▽'*)", "m(__)m", "(･_･;", "（*＾3＾）", "（`・ω・´）", "（*'▽'*）", "･:*+.\\(( °ω° ))/.:+"])
    func aCandidatePickedAgainPairsWithNothing(candidate: String) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for _ in 0..<2 {
            let view = try #require(editing.focused)
            view.setMarkedText(candidate, selectedRange: NSRange(location: (candidate as NSString).length, length: 0), replacementRange: Self.nowhere)
            view.insertText(candidate, replacementRange: Self.nowhere)
            editing.type("あ")
        }
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "Say" + candidate + "あ" + candidate + "あ")
        #expect(content.spans.isEmpty)
    }

    /// Markdown a commit holds whole still closes at the commit's last character, as a key typed there would close it.
    @Test(arguments: [
        ("*a*", "Say a", [InlineSpan(4..<5, .emphasis(.asterisk))]),
        ("**強調**", "Say 強調", [InlineSpan(4..<6, .strong(.asterisk))]),
        ("*a*、*b*", "Say *a*、b", [InlineSpan(8..<9, .emphasis(.asterisk))])
    ])
    func aCommitClosesMarkdownItHoldsWholeAtItsEnd(composed: String, text: String, spans: [InlineSpan]) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.type(" ")
        let view = try #require(editing.focused)
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == text)
        #expect(content.spans == spans)
    }

    /// In an empty block, with the caret after its placeholder (where ↑, ↓, or ⌘→ leaves it), a commit holding Markdown
    /// whole closes it at its last character too: the placeholder going takes the commit's place in the view with it.
    @Test(arguments: [("*a*", InlineSpan(0..<1, .emphasis(.asterisk))), ("**強調**", InlineSpan(0..<2, .strong(.asterisk)))])
    func aCommitAfterAnEmptyBlocksPlaceholderClosesWhatItHolds(composed: String, span: InlineSpan) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let view = try #require(editing.focused)
        view.doCommand(by: #selector(NSResponder.moveToEndOfLine(_:)))
        try #require(view.selectedRange() == NSRange(location: 1, length: 0))
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        guard case .inline(let content) = editing.document.content(at: 1) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.spans == [span])
        #expect(editing.caret == DocumentPosition(index: 1, offset: span.range.count))
    }

    /// The next composition an input method marks as it commits one closing Markdown (typing on, not Return) goes after
    /// the styled text, in the same view, which keeps the keyboard.
    @Test
    func aCompositionMarkedAsARuleClosesGoesAfterIt() throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for character in " _so_" {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText("。", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("。", replacementRange: Self.nowhere)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        #expect(editing.focused === view)
        view.insertText("可", replacementRange: Self.nowhere)
        guard case .inline(let content) = editing.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.text == "Say so。可")
        #expect(content.spans == [InlineSpan(4..<6, .emphasis(.underscore))])
    }

    /// Keys typed, a composition after them, and the paragraph once it lands.
    struct Typed: Sendable {
        let typed: String
        let composed: String
        let markdown: String
    }

    /// A composition the app lands as it unmarks (a save, a command, the keyboard leaving) is typed as a key is: one
    /// character closing Markdown converts it (a dead key's `` ` `` still waiting as a click comes), a longer one doesn't.
    @Test(arguments: [
        Typed(typed: " *so", composed: "*", markdown: "Say *so*\n\nNext.\n"),
        Typed(typed: " *s", composed: "o*", markdown: "Say \\*so\\*\n\nNext.\n")
    ], [false, true])
    func aCompositionTheAppLandsIsTypedAsAKey(typing: Typed, leaving: Bool) throws {
        let editing = Editing("Say\n\nNext.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for character in typing.typed {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        let composed = typing.composed
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        if leaving {
            editing.place(1, 0)
        } else {
            editing.list.commitMarkedText()
        }
        #expect(editing.markdown == typing.markdown)
        #expect(!editing.list.engine.isComposing)
        if leaving {
            #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        }
    }

    /// Composed over a selection, other text than the selection's closes Markdown as a key typed over it does.
    @Test(arguments: [(" *sox", "*", "Say *so*\n"), (" _so_x", "。", "Say _so_。\n"), (" *so", "so*", "Say *so*\n")])
    func aCompositionOverASelectionClosesAsTyped(typed: String, composed: String, markdown: String) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for character in typed {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        // The last character, or `so` for the last case.
        let length = (view.string as NSString).length
        view.setSelectedRange(composed == "so*" ? NSRange(location: length - 2, length: 2) : NSRange(location: length - 1, length: 1))
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        #expect(editing.markdown == markdown)
        #expect(editing.focused?.selectedRange() == NSRange(location: (editing.focused?.string as NSString?)?.length ?? -1, length: 0))
    }

    /// Text a composition puts back as it was types nothing: a delimiter it ends in, which no rule took as typed (put
    /// in whole), stays text, whether the input method named the text it reconverts or composed over the selection.
    @Test(arguments: [true, false], [false, true])
    func aReconversionPutBackClosesNothing(naming: Bool, unmarking: Bool) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.type(" *so*")
        let view = try #require(editing.focused)
        let star = NSRange(location: 7, length: 1)
        if !naming {
            view.setSelectedRange(star)
        }
        view.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0), replacementRange: naming ? star : Self.nowhere)
        if unmarking {
            editing.list.commitMarkedText()
        } else {
            view.insertText("*", replacementRange: Self.nowhere)
        }
        #expect(editing.markdown == "Say \\*so\\*\n")
    }

    /// How a composition puts back the text it began over: the input method naming it, or composing over the selection
    /// and committing it, the app landing it (unmarking), or taking the composition up again after emptying it.
    enum PutBack: CaseIterable {
        case named, committed, unmarked, resumed
    }

    /// A paragraph, the selection a composition begins over, the selection's text as the view shows it, and the
    /// paragraph once `x` is typed after the text put back.
    struct Selected: Sendable {
        let markdown: String
        let range: NSRange
        let text: String
        let typedOn: String
    }

    /// Text a composition puts back as it was over a selection keeps its spans and line breaks, however it lands:
    /// nothing changes, and there's nothing to undo.
    @Test(arguments: [
        Selected(markdown: "Say *so* now\n", range: NSRange(location: 4, length: 6), text: "so now", typedOn: "Say *so* nowx\n"),
        Selected(markdown: "やま  \nかわ\n", range: NSRange(location: 1, length: 3), text: "ま\u{2028}か", typedOn: "やま  \nかxわ\n")
    ], PutBack.allCases)
    func aSelectionPutBackKeepsItsSpans(example: Selected, putBack: PutBack) throws {
        let editing = Editing(example.markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(example.range)
        let caret = NSRange(location: (example.text as NSString).length, length: 0)
        view.setMarkedText(example.text, selectedRange: caret, replacementRange: putBack == .named ? example.range : Self.nowhere)
        if putBack == .resumed {
            view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
            view.setMarkedText(example.text, selectedRange: caret, replacementRange: Self.nowhere)
        }
        if putBack == .unmarked {
            editing.list.commitMarkedText()
        } else {
            view.insertText(example.text, replacementRange: Self.nowhere)
        }
        #expect(editing.markdown == example.markdown)
        #expect(!editing.controller.undoManager.canUndo)
        // A key typed after it takes what typing there would, not the start of the selection's.
        editing.type("x")
        #expect(editing.markdown == example.typedOn)
    }

    /// Emptied (backspaced out), a composition over a selection deleted it, as a Delete does: a style the text had
    /// whole goes on no further, for a key typed at once or once the change is read back.
    @Test(arguments: [false, true])
    func anEmptiedCompositionLeavesNoStyleItDeletedWhole(waiting: Bool) async throws {
        let editing = Editing("Say *so* now\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 4, length: 2))
        view.setMarkedText("s", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        if waiting {
            await Self.turnRunLoop()
        }
        editing.type("x")
        #expect(editing.markdown == "Say x now\n")
    }

    /// In a table cell too, a composition over a cell's whole bare link replaces it, and one closing Markdown converts it.
    @Test
    func aCompositionInACellReplacesAndClosesAsTyped() throws {
        let editing = Editing("| https://x.example | b |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 0, length: 17))
        view.setMarkedText("漢字", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.nowhere)
        view.insertText("漢字", replacementRange: Self.nowhere)
        #expect(editing.markdown == "| 漢字 | b |\n| - | - |\n")
        editing.place(0, Int.max)
        for character in " *it" {
            editing.type(String(character))
        }
        let cell = try #require(editing.focused)
        cell.setMarkedText("*。", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.nowhere)
        cell.insertText("*。", replacementRange: Self.nowhere)
        #expect(editing.markdown == "| 漢字 | b *it*。 |\n| - | - |\n")
        // Markdown a commit holds whole stays as it was given, past the first cell too.
        let after = try #require(editing.focused)
        after.setMarkedText(" *x*、", selectedRange: NSRange(location: 5, length: 0), replacementRange: Self.nowhere)
        after.insertText(" *x*、", replacementRange: Self.nowhere)
        #expect(editing.markdown == "| 漢字 | b *it*。 \\*x\\*、 |\n| - | - |\n")
    }

    /// A link or an image an input method's commit closes before more it composed converts, the caret after the commit.
    @Test(arguments: [(" [so](u", ")。", "Say [so](u)。\n", 7), (" ![a](u", ")、", "Say ![a](u)、\n", 6)])
    func aCompositionClosesALinkOrImageBeforeMore(typed: String, composed: String, markdown: String, caret: Int) throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        for character in typed {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText(composed, selectedRange: NSRange(location: (composed as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(composed, replacementRange: Self.nowhere)
        #expect(editing.markdown == markdown)
        #expect(editing.caret == DocumentPosition(index: 0, offset: caret))
    }

    /// A composition in a link's text takes away the card a click showed, as a key typed there does: left showing, the
    /// card would go as the composition lands, while a click into its field took the keyboard from the text.
    @Test
    func aCompositionTakesAwayTheCardAClickShowed() throws {
        let editing = Editing("See [the docs](https://a.example) here.\n")
        defer { editing.close() }
        try editing.clickText(0, 6)
        #expect(editing.list.engine.isLinkCardPassive)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.focused === view)
        view.insertText("可", replacementRange: Self.nowhere)
        #expect(editing.markdown == "See [th可e docs](https://a.example) here.\n")
    }
}
