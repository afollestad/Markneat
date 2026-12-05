import Foundation
import Testing

@testable import MarkneatKit

/// Notes a paste brings: one whose label the document already defines takes a label of its own
/// (`DocumentFragment.renamingFootnotes(definedIn:exceptFirst:)`), and stays a note where the paste splits a paragraph.
extension DocumentEditTests {
    /// `copied`'s blocks pasted into a new paragraph at the end of `markdown`, as saved.
    private func pasting(_ copied: String, blocks: Range<Int>? = nil, after markdown: String) -> String {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let source = MarkdownParser.parse(SourceBuffer(copied))
        let last = document.leaves.count - 1
        document.insertParagraph(after: last)
        document.paste(source.fragment(blocks: blocks ?? 0..<source.leaves.count), at: DocumentPosition(index: last + 1, offset: 0))
        expectReadsAsSaved(document)
        return String(utf8: MarkdownSerializer.serialize(document).bytes)
    }

    /// A pasted note numbered as one of the document's takes the next number above both sides', its markers and the
    /// notes naming it following; a note whose label is free keeps it.
    @Test
    func aPastedNoteWhoseNumberIsTakenTakesTheNext() {
        let copied = "A claim[^1] and[^2].\n\n[^1]: Theirs, see [^2] and `[^9]`.\n\n[^2]: Other, see [^1].\n"
        #expect(pasting(copied, after: "Here[^1].\n\n[^1]: Mine.\n")
            == "Here[^1].\n\n[^1]: Mine.\n\nA claim[^3] and[^2].\n\n[^3]: Theirs, see [^2] and `[^9]`.\n\n[^2]: Other, see [^3].\n")
    }

    /// A named note takes `-2`, then `-3`, whatever the label's case; a marker in a table row follows too.
    @Test
    func aPastedNoteWhoseNameIsTakenTakesASuffix() {
        let copied = "| A[^Smith] |\n| - |\n\n[^smith]: Theirs.\n"
        let once = pasting(copied, after: "Here[^smith].\n\n[^SMITH]: Mine.\n")
        #expect(once == "Here[^smith].\n\n[^SMITH]: Mine.\n\n| A[^smith-2] |\n| --- |\n\n[^smith-2]: Theirs.\n")
        #expect(pasting(copied, after: once).hasSuffix("| A[^smith-3] |\n| --- |\n\n[^smith-3]: Theirs.\n"))
    }

    /// A marker pasted without its note keeps its label, and names the document's note of that label; so does one
    /// whose note the document doesn't define, which stays the text it then is.
    @Test
    func aMarkerPastedWithoutItsNoteKeepsItsLabel() {
        let copied = "A claim[^1] and[^7].\n\n[^1]: Theirs.\n\n[^7]: Seven.\n"
        #expect(pasting(copied, blocks: 0..<1, after: "Here[^1].\n\n[^1]: Mine.\n") == "Here[^1].\n\n[^1]: Mine.\n\nA claim[^1] and[^7].\n")
    }

    /// Pasted into a paragraph's text, a note at the paste's end stays a note: the rest of the paragraph follows it as
    /// a paragraph, rather than joining its text and leaving its markers naming nothing.
    @Test
    func aNotePastedIntoAParagraphKeepsApartFromItsTail() {
        var document = MarkdownParser.parse(SourceBuffer("Before after.\n"))
        let source = MarkdownParser.parse(SourceBuffer("P[^n].\n\n[^n]: Note.\n"))
        let end = document.paste(source.fragment(blocks: 0..<2), at: DocumentPosition(index: 0, offset: 7))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "Before P[^n].\n\n[^n]: Note.\n\nafter.\n")
        #expect(end == DocumentPosition(index: 1, offset: document.content(at: 1).length))
        #expect(markerLabels(document.content(at: 0)) == ["n"])
    }

    /// A note the paste starts with, pasted after text, joins it and is text there: it keeps its label, rather than
    /// take one nothing defines.
    @Test
    func aNoteJoiningTextBeforeItKeepsItsLabel() {
        var document = MarkdownParser.parse(SourceBuffer("Here[^1].\n\nABCD\n\n[^1]: Mine.\n"))
        document.paste(DocumentFragment(markdown: "[^1]: Theirs.\n\nSee [^1]\n"), at: DocumentPosition(index: 1, offset: 2))
        expectReadsAsSaved(document)
        // Its opening is the text it was, escaped where it would name the document's note.
        let saved = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(saved == "Here[^1].\n\nAB\\[^1]: Theirs.\n\nSee [^1]CD\n\n[^1]: Mine.\n")
    }

    /// A cut pasted back keeps its labels: nothing defines them once the cut took the notes out.
    @Test
    func aCutPastedBackKeepsItsLabels() {
        let markdown = "Here[^1].\n\nMore[^note].\n\n[^1]: Mine.\n\n[^note]: Named.\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let cut = document.fragment(blocks: 1..<4)
        document.delete(1..<4)
        document.insertParagraph(after: 0)
        document.paste(cut, at: DocumentPosition(index: 1, offset: 0))
        expectReadsAsSaved(document)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == markdown)
    }

    /// Text pasted into a note's own text leaves it one note; a note pasted at its start stays apart from it.
    @Test
    func aNoteTakesTextPastedIntoItButNoNote() {
        var note = MarkdownParser.parse(SourceBuffer("Here[^1].\n\n[^1]: Mine note.\n"))
        note.paste(DocumentFragment(markdown: "X\n"), at: DocumentPosition(index: 1, offset: 9))
        expectReadsAsSaved(note)
        #expect(String(utf8: MarkdownSerializer.serialize(note).bytes) == "Here[^1].\n\n[^1]: MinXe note.\n")
        var start = MarkdownParser.parse(SourceBuffer("Here[^1].\n\n[^1]: Mine note.\n"))
        start.paste(DocumentFragment(markdown: "[^1]: Theirs.\n"), at: DocumentPosition(index: 1, offset: 0))
        expectReadsAsSaved(start)
        #expect(String(utf8: MarkdownSerializer.serialize(start).bytes) == "Here[^1].\n\n[^2]: Theirs.\n\n[^1]: Mine note.\n")
    }

    /// A duplicated note is a note of its own, and a paragraph duplicated with its note names the copy.
    @Test
    func aDuplicatedNoteTakesALabelOfItsOwn() {
        var note = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n[^1]: Note.\n"))
        note.duplicate(1..<2)
        expectReadsAsSaved(note)
        #expect(String(utf8: MarkdownSerializer.serialize(note).bytes) == "Text[^1].\n\n[^1]: Note.\n\n[^2]: Note.\n")
        // A copy of a copy counts on, rather than `-2-2`; a label that only looks like a copy's is its own.
        var named = MarkdownParser.parse(SourceBuffer("[^note]: Note.\n\n[^covid-19]: Year.\n"))
        named.duplicate(0..<1)
        named.duplicate(1..<2)
        named.duplicate(3..<4)
        expectReadsAsSaved(named)
        #expect(String(utf8: MarkdownSerializer.serialize(named).bytes)
            == "[^note]: Note.\n\n[^note-2]: Note.\n\n[^note-3]: Note.\n\n[^covid-19]: Year.\n\n[^covid-19-2]: Year.\n")
        var both = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n[^1]: Note.\n"))
        both.duplicate(0..<2)
        expectReadsAsSaved(both)
        #expect(String(utf8: MarkdownSerializer.serialize(both).bytes) == "Text[^1].\n\n[^1]: Note.\n\nText[^2].\n\n[^2]: Note.\n")
        #expect(markerLabels(both.content(at: 2)) == ["2"])
    }
}
