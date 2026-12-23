import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Edits to a block shown in segments, which show afresh only the segments they change.
extension EditorWindowTests {
    nonisolated static let segmentedCode = "```\n" + (0..<2_000).map { "line \($0)" }.joined(separator: "\n") + "\n```\n\nAfter.\n"
    nonisolated static let segmentedParagraph = (0..<60_000).map { "w\($0)" }.joined(separator: " ") + "\n\nAfter.\n"

    /// A code block, or a paragraph, long enough to show in segments, then a short paragraph.
    nonisolated static func segmented(paragraph: Bool) -> String {
        paragraph ? segmentedParagraph : segmentedCode
    }

    /// Replaces `range` of leaf 0's text with `string`, as find's Replace would.
    private static func replace(_ range: Range<Int>, with string: String, _ editing: Editing) {
        editing.list.engine.commitEdit(touching: 0) { $0.replaceText(in: range, ofLeaf: 0, with: string) }
        editing.list.engine.tileBlocks()
    }

    @Test(arguments: [false, true])
    func anEditInOneSegmentLeavesTheOthersAsTheyWere(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        let before = try #require(engine.segmented[id])
        let count = before.segmentCount
        #expect(count > 4)
        let firstView = try #require(engine.mounted[0]?.view)
        let heights = (0..<count).map { engine.index.height(ofItem: $0) }
        let measured = (0..<count).map { engine.index.isMeasured($0) }
        let offset = before.utf16Offset(ofSegment: 3) + 2
        Self.replace(offset..<offset, with: "INSERTED", editing)

        let after = try #require(engine.segmented[id])
        #expect(after.segmentCount == count)
        #expect(after.segment(3).contains("INSERTED"))
        #expect(editing.text(0).contains("INSERTED"))
        #expect(engine.mounted[0]?.view === firstView)
        for segment in 0..<count where segment != 3 {
            #expect(after.segment(segment) == before.segment(segment))
            #expect(engine.index.height(ofItem: segment) == heights[segment])
            #expect(engine.index.isMeasured(segment) == measured[segment])
        }
    }

    @Test(arguments: [false, true])
    func anEditInAShownSegmentShowsItAfresh(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        Self.replace(3..<3, with: "NEW", editing)
        let after = try #require(engine.segmented[id])
        let view = try #require(engine.mounted[0]?.view)
        #expect(view.string == after.segment(0))
        #expect(view.string.contains("NEW"))
    }

    @Test
    func aLongPasteIntoASegmentSplitsIt() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        let before = try #require(engine.segmented[id])
        let pasted = (0..<1_000).map { "pasted \($0)" }.joined(separator: "\n") + "\n"
        let offset = before.utf16Offset(ofSegment: 2)
        Self.replace(offset..<offset, with: pasted, editing)
        let after = try #require(engine.segmented[id])
        // 1,400 lines, split from the segment's start.
        #expect(after.segmentCount == before.segmentCount + 3)
        #expect(engine.index.count == after.segmentCount + 1)
        #expect(editing.text(0).contains("line 1999"))
    }

    @Test
    func aSegmentedBlockEditedDownToOneSegmentShowsWhole() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        let length = try #require(engine.segmented[id]).utf16Count
        Self.replace(10..<length, with: "", editing)
        #expect(engine.segmented[id] == nil)
        #expect(engine.index.count == 2)
        #expect(engine.mounted[0]?.view.string == editing.text(0))
    }

    /// The item leaf 0's view with the keyboard shows, counted from the leaf's first.
    static func keyboardSegment(_ editing: Editing) -> Int? {
        editing.focused.flatMap { editing.list.engine.item(of: $0) }.map { $0 - editing.list.engine.index.firstItem(ofLeaf: 0) }
    }

    @Test(arguments: [false, true])
    func typingInASegmentGoesInWhereTheCaretIs(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let id = editing.document.leaves[0].id
        let before = try #require(engine.segmented[id])
        let offset = before.utf16Offset(ofSegment: 2) + 3
        let text = editing.text(0)
        editing.place(0, offset)
        #expect(Self.keyboardSegment(editing) == 2)
        editing.type("XY")
        #expect(editing.text(0) == (text as NSString).replacingCharacters(in: NSRange(location: offset, length: 0), with: "XY"))
        #expect(editing.caret == DocumentPosition(index: 0, offset: offset + 2))
        #expect(engine.segmented[id]?.segmentCount == before.segmentCount)
        #expect(Self.keyboardSegment(editing) == 2)

        editing.list.undo()
        #expect(editing.text(0) == text)
        editing.list.redo()
        #expect(editing.text(0).contains("XY"))
    }

    /// An accent written as its own character is other text than the letter with it, though Swift calls them equal.
    @Test(arguments: [false, true])
    func anAccentTypedOverItsOtherFormInASegmentIsAnEdit(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let offset = segments.utf16Offset(ofSegment: 2) + 3
        Self.replace(offset..<offset, with: "\u{E9}", editing)
        editing.place(0, offset + 1)
        let view = try #require(editing.focused)
        view.insertText("e\u{301}", replacementRange: NSRange(location: view.selectedRange().location - 1, length: 1))
        #expect((editing.text(0) as NSString).substring(with: NSRange(location: offset, length: 2)).utf16.elementsEqual("e\u{301}".utf16))
        let shown = try #require(engine.segmented[editing.document.leaves[0].id]).segment(2)
        #expect(view.string.utf16.elementsEqual(shown.utf16))
        #expect(editing.caret == DocumentPosition(index: 0, offset: offset + 2))
    }

    /// Backspace at a segment's start deletes what's before it, in the segment before: a code block's hidden line break,
    /// a paragraph's character; Delete at a segment's end, what's after it.
    @Test(arguments: [(false, false), (false, true), (true, false), (true, true)])
    func aDeleteAtASegmentsEdgeTakesTheCharacterAcrossIt(paragraph: Bool, forward: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let start = segments.utf16Offset(ofSegment: 2)
        let text = editing.text(0) as NSString
        // Where segment 1 ends: before the hidden break in code, where segment 2 starts in a paragraph.
        let end = paragraph ? start : start - 1
        engine.placeCaret(at: DocumentPosition(index: 0, offset: forward ? end : start), upstream: forward)
        #expect(Self.keyboardSegment(editing) == (forward ? 1 : 2))
        editing.press(forward ? #selector(NSResponder.deleteForward(_:)) : #selector(NSResponder.deleteBackward(_:)))
        let deleted = forward ? (paragraph ? start : start - 1) : start - 1
        #expect(editing.text(0) == text.replacingCharacters(in: NSRange(location: deleted, length: 1), with: ""))
        #expect(editing.caret == DocumentPosition(index: 0, offset: deleted))
        #expect(editing.document.leaves.count == 2)

        editing.list.undo()
        #expect(editing.text(0) == text as String)
    }

    /// ← at a segment's start goes on into the segment before, and → back; ↓ on a segment's last line goes on to the
    /// first line of the one after.
    @Test(arguments: [false, true])
    func arrowsCrossSegmentEdges(paragraph: Bool) throws {
        let editing = Editing(Self.segmented(paragraph: paragraph))
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let start = segments.utf16Offset(ofSegment: 2)
        editing.place(0, start)
        editing.press(#selector(NSResponder.moveLeft(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: start - 1))
        #expect(Self.keyboardSegment(editing) == 1)
        editing.press(#selector(NSResponder.moveRight(_:)))
        editing.press(#selector(NSResponder.moveRight(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: start + 1))
        #expect(Self.keyboardSegment(editing) == 2)

        guard !paragraph else {
            return
        }
        let text = editing.text(0) as NSString
        editing.place(0, text.range(of: "line 799\n").location)
        // A line on, not the next segment's top.
        var top = editing.list.engine.visibleTop
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: text.range(of: "line 800\n").location))
        #expect(Self.keyboardSegment(editing) == 2)
        #expect(abs(editing.list.engine.visibleTop - top) < 40)
        top = editing.list.engine.visibleTop
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret == DocumentPosition(index: 0, offset: text.range(of: "line 799\n").location))
        #expect(abs(editing.list.engine.visibleTop - top) < 40)
    }

    @Test
    func aLineBreakTypedInAParagraphsSegmentIsAHardBreak() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[0].id])
        let offset = (editing.text(0) as NSString).range(of: " ", range: NSRange(location: segments.utf16Offset(ofSegment: 2), length: 100)).location
        editing.place(0, offset)
        editing.press(#selector(NSTextView.insertLineBreak(_:)))
        #expect((editing.text(0) as NSString).character(at: offset) == 0x2028)
        let markdown = String(utf8: MarkdownSerializer.serialize(editing.document).bytes)
        #expect(!markdown.contains("&#10;"))
        #expect(markdown.contains("\\\n"))
    }

    /// Inside raw HTML, which would hold a hard break as written, it stays text, as where the paragraph shows whole.
    @Test
    func aLineBreakTypedInRawHTMLInAParagraphsSegmentStaysText() throws {
        let editing = Editing("Some <span class=\"x\">text</span> " + Self.segmentedParagraph)
        defer { editing.close() }
        let id = editing.document.leaves[0].id
        try #require(editing.list.engine.segmented[id] != nil)
        editing.place(0, 10)
        editing.press(#selector(NSTextView.insertLineBreak(_:)))
        #expect(editing.text(0).hasPrefix("Some <span\n class"))
        #expect(editing.list.engine.segmented[id]?.utf16Count == editing.text(0).utf16.count)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 11))
    }

    /// A click in a later segment while a composition is open in an earlier one lands where it pressed once the
    /// composition does.
    @Test
    func aPlaceInALaterSegmentFoundWhileComposingCountsTheComposition() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        editing.place(0, segments.utf16Offset(ofSegment: 2) - 1)
        let composing = try #require(editing.focused)
        let later = try #require(engine.mounted[engine.index.firstItem(ofLeaf: 0) + 2]?.view)
        let rect = engine.caretRect(in: later, at: 10)
        let point = CGPoint(x: rect.minX + 1, y: rect.midY)
        composing.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let found = try #require(engine.position(at: point))
        let landed = engine.commitMarkedText(carrying: found).position
        #expect(landed == engine.position(at: point))
        #expect(landed.offset == segments.utf16Offset(ofSegment: 2) + 2 + 10)
    }

    /// One that re-splits its segment as it lands too.
    @Test
    func aPlaceFoundWhileComposingEnoughToSplitTheSegmentHolds() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        editing.place(0, segments.utf16Offset(ofSegment: 2) - 1)
        let composing = try #require(editing.focused)
        let item = engine.index.firstItem(ofLeaf: 0) + 2
        let pressed = try #require(engine.mounted[item]?.view.string as NSString?).substring(with: NSRange(location: 10, length: 5))
        let composition = String(repeating: "あ", count: 3_000)
        let unreplaced = NSRange(location: NSNotFound, length: 0)
        composing.setMarkedText(composition, selectedRange: NSRange(location: 3_000, length: 0), replacementRange: unreplaced)
        // The composition's growth can show the later segment in another view.
        let later = try #require(engine.mounted[item]?.view)
        let rect = engine.caretRect(in: later, at: 10)
        let found = try #require(engine.position(at: CGPoint(x: rect.minX + 1, y: rect.midY)))
        let landed = engine.commitMarkedText(carrying: found).position
        #expect(try #require(engine.segmented[editing.document.leaves[0].id]).segmentCount > segments.segmentCount)
        #expect((editing.text(0) as NSString).substring(with: NSRange(location: landed.offset, length: 5)) == pressed)
    }

    /// Not the first of its block's segments to mount on the way back.
    @Test
    func theKeyboardComesBackToACaretKeptInALaterSegment() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let offset = segments.utf16Offset(ofSegment: 3) + 5
        editing.place(0, offset)
        editing.window.makeFirstResponder(nil)
        engine.scroll(toLeaf: 1)
        engine.tileBlocks()
        try #require(engine.mounted[engine.index.firstItem(ofLeaf: 0) + 3] == nil)
        engine.scroll(toLeaf: 0, segment: 2)
        engine.tileBlocks()
        #expect(engine.restoreKeptPlace())
        #expect(editing.caret == DocumentPosition(index: 0, offset: offset))
        #expect(Self.keyboardSegment(editing) == 3)
    }

    /// Return in a segmented paragraph splits it where the caret is, not where its segment starts.
    @Test
    func returnInASegmentedParagraphSplitsItAtTheCaret() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[0].id])
        let offset = segments.utf16Offset(ofSegment: 3) + 5
        let text = editing.text(0) as NSString
        editing.place(0, offset)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.count == 3)
        #expect(editing.text(0) == text.substring(to: offset))
        #expect(editing.text(1) == text.substring(from: offset))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// Return in a segmented code block is a line of it, in the segment the caret is in.
    @Test
    func returnInASegmentedCodeBlockBreaksTheLine() throws {
        let editing = Editing(Self.segmentedCode)
        defer { editing.close() }
        let text = editing.text(0) as NSString
        let offset = text.range(of: "line 1234").location + 6
        editing.place(0, offset)
        let segment = Self.keyboardSegment(editing)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.text(0) == text.replacingCharacters(in: NSRange(location: offset, length: 0), with: "\n"))
        #expect(editing.caret == DocumentPosition(index: 0, offset: offset + 1))
        #expect(Self.keyboardSegment(editing) == segment)
    }

    @Test
    func formattingStaysOffInAParagraphsSegments() throws {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[0].id])
        let start = segments.utf16Offset(ofSegment: 2) + 1
        editing.place(0, start)
        #expect(!engine.canFormat(.bold))
        engine.formatInline(.bold)
        editing.type("z")
        engine.select(anchor: DocumentPosition(index: 0, offset: start), focus: DocumentPosition(index: 0, offset: start + 4))
        #expect(!engine.canFormat(.bold))
        engine.formatInline(.bold)
        #expect(!editing.markdown.contains("**"))
        engine.select(anchor: DocumentPosition(index: 0, offset: start), focus: DocumentPosition(index: 1, offset: 2))
        engine.formatInline(.bold)
        #expect(!editing.markdown.contains("**"))
        engine.select(anchor: DocumentPosition(index: 0, offset: start), focus: DocumentPosition(index: 0, offset: start + 4))
        #expect(!engine.pasteLinkOverSelection("https://example.com"))
    }

    @Test
    func boldOverASelectionThroughCodeInSegmentsStylesTheParagraphs() {
        let editing = Editing("Before.\n\n" + Self.segmentedCode)
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(0, 0)
        engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 2, offset: 6))
        engine.formatInline(.bold)
        #expect(editing.markdown.hasPrefix("**Before.**\n"))
        #expect(editing.markdown.hasSuffix("**After.**\n"))
    }
}
