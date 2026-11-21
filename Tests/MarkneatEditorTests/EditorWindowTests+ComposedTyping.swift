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

    /// An edit after a composition's commit isn't composed: text put in whole over a selection from a cell's bare link
    /// across into the next cell (the cells kept, `spliceCells`) leaves the link, as after a key typed.
    @Test
    func anEditAfterACompositionIsntComposed() throws {
        let editing = Editing("| https://x.example | b |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        let view = try #require(editing.focused)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("あ", replacementRange: Self.nowhere)
        try #require(editing.focused).setSelectedRange(NSRange(location: 0, length: 19))
        editing.type("hello world")
        #expect(editing.markdown == "| [hello world](https://x.example) | あ |\n| - | - |\n")
    }

    /// A delimiter or punctuation an input method commits last closes the Markdown before it, as typed directly:
    /// Kotoeri's `。` after `_so_`, or a `*` it composed, alone or ending more.
    @Test(arguments: [
        (" _so_", "。", "Say so。", InlineSpan(4..<6, .emphasis(.underscore))),
        (" *so", "*", "Say so", InlineSpan(4..<6, .emphasis(.asterisk))),
        (" *s", "o*", "Say so", InlineSpan(4..<6, .emphasis(.asterisk))),
        (" ~~so~", "~", "Say so", InlineSpan(4..<6, .strikethrough(.tilde(count: 2))))
    ])
    func aCompositionClosesTheMarkdownItEnds(typed: String, composed: String, text: String, span: InlineSpan) throws {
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
        #expect(content.spans == [span])
        #expect(editing.focused === view)
        #expect(editing.caret == DocumentPosition(index: 0, offset: (text as NSString).length))
        // Undone, the Markdown is back as typed.
        editing.controller.undoManager.undo()
        #expect(editing.text(0) == "Say" + typed + composed)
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

    /// A reconversion put back as it was types nothing: a delimiter it ends in, which no rule took as typed (put in
    /// whole), stays text.
    @Test
    func aReconversionPutBackClosesNothing() throws {
        let editing = Editing("Say\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.type(" *so*")
        let view = try #require(editing.focused)
        view.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 7, length: 1))
        view.insertText("*", replacementRange: Self.nowhere)
        #expect(editing.markdown == "Say \\*so\\*\n")
    }

    /// A composition in a link's text takes away the card a click showed, as a key typed there does: left showing, the
    /// card would go as the composition lands, while a click into its field took the keyboard from the text.
    @Test
    func aCompositionTakesAwayTheCardAClickShowed() throws {
        let editing = Editing("See [the docs](https://a.example) here.\n")
        defer { editing.close() }
        try editing.clickText(0, 6)
        #expect(editing.list.isLinkCardPassive)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        #expect(editing.list.linkCard == nil)
        #expect(editing.focused === view)
        view.insertText("可", replacementRange: Self.nowhere)
        #expect(editing.markdown == "See [th可e docs](https://a.example) here.\n")
    }
}
