import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Footnote markers in the rendered view: typed as `[^label]`, shown anew as a note comes to be defined, typed beside,
/// and read by Services and VoiceOver as what they are.
extension EditorWindowTests {
    private func markerCount(_ editing: Editing, leaf: Int) -> Int {
        editing.document.content(at: leaf).asInline.spans.count { if case .footnoteReference = $0.style { true } else { false } }
    }

    /// Whether the block of `leaf` draws a marker at `offset` of its text.
    private func showsMarker(_ editing: Editing, leaf: Int, at offset: Int) -> Bool {
        guard let storage = Self.view(editing, leaf: leaf)?.textStorage, offset < storage.length,
              let attachment = storage.attribute(.attachment, at: offset, effectiveRange: nil) as? NSTextAttachment else {
            return false
        }
        return attachment.attachmentCell is FootnoteCell
    }

    /// A marker stays on the line of the text it follows, however the paragraph wraps: no line starts with one.
    @Test
    func aMarkerNeverStartsALine() throws {
        // A marker after every word: wherever a line ends, one is next to it.
        let words = (1...80).map { "w\(String(repeating: "o", count: $0 % 7))d.[^1]" }.joined(separator: " ")
        let editing = Editing(words + "\n\n[^1]: A note.\n")
        defer { editing.close() }
        let view = try #require(Self.view(editing, leaf: 0))
        let layout = try #require(view.layoutManager)
        let text = view.string as NSString
        var starts: [Int] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, glyphs, _ in
            starts.append(layout.characterIndexForGlyph(at: glyphs.location))
        }
        try #require(starts.count > 3)
        #expect(starts.allSatisfy { text.character(at: $0) != 0xFFFC })
    }

    /// `[^1]` typed, for a note the document defines, becomes its marker as an undo step of its own, which puts the
    /// text back; for a note it doesn't, it stays the text typed.
    @Test
    func typingAReferenceMakesItsMarker() {
        let editing = Editing("See\n\n[^1]: A note.\n")
        defer { editing.close() }
        editing.place(0, 3)
        for key in [" ", "[", "^", "1", "]"] {
            editing.type(key)
        }
        #expect(editing.text(0) == "See \u{FFFC}")
        #expect(markerCount(editing, leaf: 0) == 1)
        #expect(showsMarker(editing, leaf: 0, at: 4))
        #expect(editing.caret == DocumentPosition(index: 0, offset: 5))
        #expect(editing.controller.undoManager.undoMenuItemTitle == "Undo Footnote")
        #expect(editing.markdown == "See [^1]\n\n[^1]: A note.\n")
        editing.list.undo()
        #expect(editing.text(0) == "See [^1]")
        editing.place(0, 8)
        for key in [" ", "[", "^", "2", "]"] {
            editing.type(key)
        }
        #expect(editing.text(0) == "See [^1] [^2]")
    }

    /// Text typed after a marker, or before it, is text beside it: the marker stays one, and saves as it was.
    @Test
    func typingBesideAMarkerLeavesItWhole() {
        let editing = Editing("See[^1] here.\n\n[^1]: A note.\n")
        defer { editing.close() }
        #expect(editing.text(0) == "See\u{FFFC} here.")
        editing.place(0, 4)
        editing.type("x")
        editing.place(0, 3)
        editing.type("y")
        #expect(editing.text(0) == "Seey\u{FFFC}x here.")
        #expect(markerCount(editing, leaf: 0) == 1)
        #expect(showsMarker(editing, leaf: 0, at: 4))
        let saved = MarkdownSerializer.serialize(editing.document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes).hasPrefix("Seey[^1]x here.\n"))
    }

    /// A note's label typed over shows the untouched blocks naming the old label and the new one anew: their markers go
    /// back to text, and their text becomes markers.
    @Test
    func relabellingANoteShowsTheBlocksNamingItAnew() {
        let editing = Editing("See [^1] and [^2].\n\n[^1]: A note.\n")
        defer { editing.close() }
        #expect(showsMarker(editing, leaf: 0, at: 4))
        editing.place(1, 3)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type("2")
        #expect(editing.document.references.definesFootnote("2"))
        #expect(editing.text(0) == "See [^1] and \u{FFFC}.")
        #expect(Self.view(editing, leaf: 0)?.string == "See [^1] and \u{FFFC}.")
        #expect(showsMarker(editing, leaf: 0, at: 13))
    }

    /// A paragraph too long to show styled, shown in segments of its text, shows its marker as text once the note is
    /// gone, as the document reads it, and its marker again once the deletion is undone.
    @Test
    func aLongParagraphShowsItsMarkerAnewAsTheNoteGoes() throws {
        let long = "[^1] " + String(repeating: "word ", count: BlockRenderer.paragraphSegmentThreshold / 5 + 100) + "end."
        let editing = Editing(long + "\n\n[^1]: A note.\n")
        defer { editing.close() }
        let id = editing.document.leaves[0].id
        #expect(try #require(editing.list.engine.segmented[id]).segment(0).hasPrefix("\u{FFFC} word"))
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: 13))
        editing.list.engine.deleteSelection(named: "Delete")
        #expect(!editing.document.references.definesFootnote("1"))
        #expect(try #require(editing.list.engine.segmented[id]).segment(0).hasPrefix("[^1] word"))
        editing.list.undo()
        #expect(try #require(editing.list.engine.segmented[id]).segment(0).hasPrefix("\u{FFFC} word"))
    }

    /// A paragraph shown in segments that a block put in above has moved down is still found as its note goes, and shows
    /// its marker as text.
    @Test
    func aLongParagraphMovedDownShowsItsMarkerAnewAsTheNoteGoes() throws {
        let long = "[^1] " + String(repeating: "word ", count: BlockRenderer.paragraphSegmentThreshold / 5 + 100) + "end."
        let editing = Editing("Intro.\n\n" + long + "\n\n[^1]: A note.\n")
        defer { editing.close() }
        let id = editing.document.leaves[1].id
        editing.place(0, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves[2].id == id)
        editing.list.engine.select(anchor: DocumentPosition(index: 3, offset: 0), focus: DocumentPosition(index: 3, offset: 13))
        editing.list.engine.deleteSelection(named: "Delete")
        #expect(!editing.document.references.definesFootnote("1"))
        #expect(try #require(editing.list.engine.segmented[id]).segment(0).hasPrefix("[^1] word"))
    }

    /// Two paragraphs shown in segments, whose markers go back to text as Replace relabels their note to one already
    /// taken, giving each more segments: the one scrolled into stays at the top of the view, at the segment it was at, its segments on
    /// screen showing the text.
    @Test
    func longParagraphsGrowingSegmentsKeepTheirPlace() throws {
        let long = String(repeating: "w[^1] ", count: BlockRenderer.paragraphSegmentThreshold / 6 + 100)
        let editing = Editing(long + "\n\n" + long + "\n\n[^1]: A note.\n\n[^2]: Taken.\n")
        defer { editing.close() }
        let ids = editing.document.leaves.elements(in: 0..<2).map(\.id)
        let counts = try ids.map { try #require(editing.list.engine.segmented[$0]).segmentCount }
        editing.list.engine.scroll(toLeaf: 1, segment: 1)
        let before = try #require(editing.list.engine.topPlace())
        #expect(before.leaf == 1 && before.segment == 1)
        let client = editing.list.findClient
        let match = NSRange(location: DocumentText(editing.document).start(ofLeaf: 2) + 2, length: 1)
        #expect(client.shouldReplaceCharacters(inRanges: [NSValue(range: match)], with: ["2"]))
        client.replaceCharacters(in: match, with: "2")
        client.didReplaceCharacters()
        #expect(!editing.document.references.definesFootnote("1"))
        #expect(try ids.map { try #require(editing.list.engine.segmented[$0]).segmentCount } != counts)
        let after = try #require(editing.list.engine.topPlace())
        #expect(after.leaf == 1 && after.segment == 1)
        let shown = editing.list.engine.mounted.filter { editing.list.engine.index.leaf(ofItem: $0.key) == 1 }.map { $0.value.view.textBlock.string }
        #expect(!shown.isEmpty && shown.allSatisfy { $0.contains("w[^1] ") && !$0.contains("\u{FFFC}") })
    }

    /// Replace relabelling notes where their markers can't follow (to a label taken, or two into one) leaves the caret
    /// after the same text in a block whose marker goes back to text, where the next key lands after it, not inside it.
    @Test(arguments: [
        ("See [^1] here.\n\n[^1]: A note.\n\n[^2]: Taken.\n", [1], "See [^1] here.", "See [^1]x here."),
        // Another reference becoming a marker as this one goes: the block's length stays the same.
        ("See [^1] and [^2].\n\n[^1]: A note.\n\n[^3]: Another.\n", [1, 2], "See [^1] and \u{FFFC}.", "See [^1]x and \u{FFFC}.")
    ])
    func aReplaceRelabellingANoteKeepsTheCaretAfterTheMarker(_ markdown: String, definitions: [Int], relabelled: String, typed: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 5)
        let client = editing.list.findClient
        let matches = definitions.map { NSRange(location: DocumentText(editing.document).start(ofLeaf: $0) + 2, length: 1) }
        #expect(client.shouldReplaceCharacters(inRanges: matches.map { NSValue(range: $0) }, with: matches.map { _ in "2" }))
        for match in matches {
            client.replaceCharacters(in: match, with: "2")
        }
        client.didReplaceCharacters()
        #expect(editing.text(0) == relabelled)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 8))
        editing.type("x")
        #expect(editing.text(0) == typed)
    }

    /// Replace All editing the caret's block as well as relabelling the note its marker names to one already taken
    /// leaves the caret after the same text: past the replacement and the marker gone back to text both.
    @Test
    func aReplaceAllEditingTheCaretsBlockKeepsItAfterTheSameText() {
        let editing = Editing("See [^1] here 1.\n\n[^1]: A note.\n\n[^2]: Taken.\n")
        defer { editing.close() }
        #expect(editing.text(0) == "See \u{FFFC} here 1.")
        editing.place(0, 13)
        let client = editing.list.findClient
        let ranges = [NSRange(location: DocumentText(editing.document).start(ofLeaf: 1) + 2, length: 1), NSRange(location: 11, length: 1)]
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["2", "2"]))
        for range in ranges {
            client.replaceCharacters(in: range, with: "2")
        }
        client.didReplaceCharacters()
        #expect(editing.text(0) == "See [^1] here 2.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 16))
    }

    /// A service and VoiceOver read a marker as what it is: its Markdown, and a footnote by its label.
    @Test
    func servicesAndVoiceOverReadAMarker() throws {
        let editing = Editing("See[^1] here.\n\n[^1]: A note.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 9))
        #expect(editing.list.servicesText() == "See[^1] here")
        let string = try #require(editing.list.accessibilityAttributedText(in: NSRange(location: 0, length: 9)))
        let marker = string.attribute(.accessibilityAttachment, at: 3, effectiveRange: nil) as? InlineAccessibilityElement
        #expect(marker?.accessibilityLabel() == "Footnote 1")
    }

    /// A selection from a paragraph, over its marker's note, into the next paragraph, deleted: the marker goes back to
    /// its text, the caret stays where the two paragraphs met, and typing goes on from there.
    @Test
    func deletingAcrossANoteTurnsItsMarkerToText() {
        let editing = Editing("Claim[^1] and more.\n\n[^1]: Source.\n\nNext paragraph.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 2, offset: 4))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.text(0) == "Claim[^1] paragraph.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 9))
        editing.type(",")
        #expect(editing.markdown == "Claim[^1], paragraph.\n")
    }

    /// Typing over a selection from past a marker, over its note, to a divider puts what's typed after the marker's text,
    /// not inside it.
    @Test
    func typingOverANoteGoesAfterItsMarkersText() {
        let editing = Editing("Claim[^1] and more.\n\n[^1]: Source.\n\n---\n\nNext\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 2, offset: 0))
        editing.list.canvas.insertText("X")
        #expect(editing.markdown == "Claim[^1]X\n\nNext\n")
    }

    /// A block holding a marker dragged by its handle below another keeps its marker, written as it was.
    @Test
    func aBlockDraggedKeepsItsMarker() throws {
        let editing = Editing("Cited[^1] here.\n\nSecond.\n\nThird.\n\n[^1]: A note.\n")
        defer { editing.close() }
        let handle = try editing.handle(0)
        let below = try editing.point(2, 6)
        try editing.drag(from: handle, through: [NSPoint(x: handle.x, y: below.y - 4), NSPoint(x: handle.x, y: below.y - 12)])
        #expect(editing.markdown == "Second.\n\nThird.\n\nCited[^1] here.\n\n[^1]: A note.\n")
        #expect(markerCount(editing, leaf: 2) == 1)
    }
}
