import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Places in a block showing more than its model counts (`BlockListView+ShownOffsets.swift`): spaces a save dropped, as a
/// block past what a commit takes back shows, and a leaf the parser measured short of its text. The list's selection
/// counts in what the block shows, what's found in the model's text (find, Writing Tools, a workspace search) is placed
/// where the block shows it, and a commit takes back the blanks the view's model holds.
extension EditorWindowTests {
    /// `markdown` with a space typed before leaf `leaf`'s first line break, which a save then drops from the model while
    /// the block keeps showing it (the view's document set to the one read back, with no commit to take it back).
    private static func droppedSpace(_ markdown: String, leaf: Int) -> Editing {
        let editing = Editing(markdown)
        editing.place(leaf, 3)
        editing.type(" ")
        readBackAsSaved(editing, leaf: leaf)
        return editing
    }

    static func view(_ editing: Editing, leaf: Int) -> TextBlockView? {
        editing.list.mounted[editing.list.index.firstItem(ofLeaf: leaf)]?.view
    }

    /// ⌘A takes in all the last block shows, so Delete leaves nothing of it.
    @Test
    func selectingAllTakesAllTheLastBlockShows() {
        let editing = Self.droppedSpace("Intro.\n\nabc\ndef ghi\n", leaf: 1)
        defer { editing.close() }
        #expect(Self.view(editing, leaf: 1)?.string == "abc  def ghi")
        editing.list.selectAll()
        #expect(editing.list.selection?.end == DocumentPosition(index: 1, offset: 12))
        editing.list.deleteSelection(named: "Delete")
        #expect(editing.document.leaves.count == 1 && editing.text(0).isEmpty)

        // Off screen, the last block is mounted for it, from its render from before the save, which shows the space.
        let filler = (1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let long = Editing(filler + "\n\nabc\ndef ghi\n")
        defer { long.close() }
        let last = long.document.leaves.count - 1
        long.place(last, 3)
        long.type(" ")
        // Away and back, so its view goes and its render, with the space, is kept; then away again after the save.
        long.place(0, 0)
        long.list.tileBlocks()
        long.place(last - 1, 0)
        Self.readBackAsSaved(long, leaf: last)
        long.place(0, 0)
        long.list.tileBlocks()
        #expect(long.list.mounted[long.list.index.firstItem(ofLeaf: last)] == nil)
        long.list.selectAll()
        #expect(Self.view(long, leaf: last)?.string == "abc  def ghi")
        #expect(long.list.selection?.end == DocumentPosition(index: last, offset: 12))
    }

    /// ⇧⌘↓, Shift-moving back into a block, and a drag ending in the gap after a block end the selection past all the
    /// block shows.
    @Test
    func extendingToABlocksEndTakesAllItShows() throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        let end = DocumentPosition(index: 0, offset: 12)
        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.list.selection == DocumentSelection(anchor: DocumentPosition(index: 1, offset: 0), focus: end))

        let below = try #require(Self.view(editing, leaf: 0)).frameInList.maxY + 1
        #expect(editing.list.position(at: NSPoint(x: 100, y: below)) == end)

        let last = Self.droppedSpace("Intro.\n\nabc\ndef ghi\n", leaf: 1)
        defer { last.close() }
        last.place(0, 0)
        last.press(#selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        #expect(last.list.selection?.focus == DocumentPosition(index: 1, offset: 12))
        #expect(last.list.position(at: NSPoint(x: 100, y: last.list.canvas.bounds.maxY - 1)) == DocumentPosition(index: 1, offset: 12))
        // ⇧↓ on the last line of the last block, which stays the block's own selection.
        last.place(1, 9)
        last.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(last.focused?.selectedRange() == NSRange(location: 9, length: 3))
    }

    /// ⇧Page Down landing in the lower half of a block a page down that isn't mounted (the window taller than what's
    /// mounted beyond it) ends the selection past all the block shows once it is.
    @Test
    func shiftPageIntoABlockNotMountedTakesAllItShows() throws {
        let filler = (1...60).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let lines = (1...20).map { "line \($0)" }.joined(separator: "\n")
        let editing = Editing(filler + "\n\nabc\ndef ghi\n" + lines + "\n\n" + filler + "\n", height: 900)
        defer { editing.close() }
        let target = 60
        editing.place(target, 3)
        editing.type(" ")
        // Away, so its render, with the space, is kept, and back for the save.
        editing.place(editing.document.leaves.count - 1, 0)
        editing.list.tileBlocks()
        editing.place(target - 1, 0)
        Self.readBackAsSaved(editing, leaf: target)
        let shownEnd = try #require(Self.view(editing, leaf: target)?.string.utf16.count)
        try #require(shownEnd == editing.list.length(ofLeaf: target) + 1)
        // Scrolled so that a page down from the last line on screen lands three quarters down the block, which is
        // further below the screen than what's mounted.
        let geometry = editing.list.columnGeometry()
        let top = editing.list.blockTop(ofLeaf: target, geometry)
        let height = editing.list.blockBottom(ofLeaf: target, geometry) - top
        let distance = editing.list.contentView.bounds.height - editing.list.theme.pointsPerEm * 1.5
        let visibleTop = top + height * 0.75 - distance - editing.list.contentView.bounds.height + 15
        editing.list.contentView.scroll(to: NSPoint(x: 0, y: visibleTop))
        editing.list.reflectScrolledClipView(editing.list.contentView)
        editing.list.tileBlocks()
        try #require(Self.view(editing, leaf: target) == nil)
        let visibleBottom = editing.list.contentView.documentVisibleRect.maxY
        let last = try #require((0..<target).last { leaf in (Self.view(editing, leaf: leaf)?.frameInList.maxY ?? .infinity) <= visibleBottom })
        editing.place(last, 0)
        editing.press(#selector(NSResponder.pageDownAndModifySelection(_:)))
        #expect(editing.list.selection?.focus == DocumentPosition(index: target, offset: shownEnd))
    }

    /// ⇧Page Down landing inside a mounted block ends the selection where it lands, not at the block's end.
    @Test
    func shiftPageIntoAMountedBlockEndsWhereItLands() {
        let long = String(repeating: "lantern harbor maple ", count: 120)
        let editing = Editing("Intro.\n\n" + long + "\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.pageDownAndModifySelection(_:)))
        let focus = editing.list.selection?.focus
        #expect(focus?.index == 1)
        #expect((focus?.offset ?? 0) > 0 && (focus?.offset ?? .max) < editing.list.length(ofLeaf: 1))
    }

    /// A selection held while a new text size shows its block afresh, from the model, without the space, keeps the text
    /// it had: a Delete then takes what was selected.
    @Test
    func aSelectionHeldThroughANewTextSizeKeepsItsText() throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 9), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.setTheme(EditorTheme(textSize: 16, accent: EditorWindowTests.accent))
        #expect(Self.view(editing, leaf: 0)?.string == "abc def ghi")
        #expect(editing.list.selection?.anchor == DocumentPosition(index: 0, offset: 8))
        editing.list.deleteSelection(named: "Delete")
        #expect(editing.text(0) == "abc def xt.")
    }

    /// So does a selection in the block the keyboard last had, with the keyboard elsewhere: Find Next goes on from its text.
    @Test
    func aSelectionLeftThroughANewTextSizeKeepsItsText() throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 9), focus: DocumentPosition(index: 0, offset: 12))
        editing.window.makeFirstResponder(nil)
        editing.list.setTheme(EditorTheme(textSize: 16, accent: EditorWindowTests.accent))
        let view = try #require(Self.view(editing, leaf: 0))
        #expect(view.string == "abc def ghi" && view.selectedRange() == NSRange(location: 8, length: 3))
    }

    /// So does the caret in such a block: typed after a word, the text lands after it.
    @Test
    func theCaretThroughANewTextSizeKeepsItsPlace() {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.place(0, 8)
        editing.list.setTheme(EditorTheme(textSize: 16, accent: EditorWindowTests.accent))
        editing.type("X")
        #expect(editing.text(0) == "abc defX ghi")
    }

    /// A block shown again as it showed (its render from before the save, as when the list turns read-only and back)
    /// keeps the selection's ends where they were, a space it shows included.
    @Test
    func aSelectionHeldThroughTheSameRenderStays() throws {
        let filler = (1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let editing = Editing("abc\ndef ghi\n\nNext.\n\n" + filler + "\n")
        defer { editing.close() }
        let last = editing.document.leaves.count - 1
        editing.place(0, 3)
        editing.type(" ")
        // Away and back, so its render, with the space, is kept, then the save.
        editing.place(last, 0)
        editing.list.tileBlocks()
        editing.place(1, 0)
        Self.readBackAsSaved(editing, leaf: 0)
        #expect(Self.view(editing, leaf: 0)?.string == "abc  def ghi")
        // From between the two spaces it shows.
        let selection = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.select(anchor: selection.anchor, focus: selection.focus)
        editing.list.isEditable = false
        editing.list.isEditable = true
        #expect(Self.view(editing, leaf: 0)?.string == "abc  def ghi")
        #expect(editing.list.selection == selection)
    }

    /// A match starting at a block's break (a pattern starting with a line break) is empty in that block: selected at
    /// the end of what it shows, not over the space the save dropped.
    @Test
    func aMatchFromABlocksBreakIsEmptyInIt() throws {
        let editing = Editing("abc\n\nNext.\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 0)
        let view = try #require(editing.focused)
        #expect(view.string == "abc ")
        editing.list.selectFound(NSRange(location: 3, length: 3))
        #expect(view.selectedRange() == NSRange(location: 4, length: 0))

        // So is a range VoiceOver selects from the document's end, clamped there.
        let last = Editing("abc\n")
        defer { last.close() }
        last.place(0, 3)
        last.type(" ")
        Self.readBackAsSaved(last, leaf: 0)
        last.list.canvas.setAccessibilitySelectedTextRange(NSRange(location: 3, length: 1))
        #expect(last.focused?.selectedRange() == NSRange(location: 4, length: 0))
    }

    /// A workspace search's match, found in the model's text, is selected where the block shows it.
    @Test
    func aWorkspaceMatchIsSelectedWhereItShows() {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.controller.select(from: DocumentPosition(index: 0, offset: 8), to: DocumentPosition(index: 0, offset: 11))
        #expect(editing.focused?.selectedRange() == NSRange(location: 9, length: 3))
    }

    /// A block saved without the space and still showing it, with the view given the document the save re-based (as it
    /// is past what a commit takes back): find's text holds no stray space, a match selects the text it found, and a place
    /// between the space and the line break counts in the model as the end of the first line, the break after it.
    @Test
    func aBlockSavedWithoutItsSpaceIsFoundWhereItShows() throws {
        let editing = Editing("abc\ndef ghi\n\nNext.\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        editing.list.document = MarkdownSerializer.serialize(editing.document).document
        editing.place(1, 0)
        editing.type("X")
        let view = try #require(Self.view(editing, leaf: 0))
        #expect(view.string == "abc  def ghi")
        let text = DocumentText(editing.document)
        #expect(text.text(ofLeaf: 0) == "abc def ghi")
        #expect(text.start(ofLeaf: 1) == 12)
        editing.list.selectFound(NSRange(location: 8, length: 3))
        #expect(view.selectedRange() == NSRange(location: 9, length: 3))
        #expect(editing.list.modelPosition(ofShown: DocumentPosition(index: 0, offset: 4)) == DocumentPosition(index: 0, offset: 3))
        #expect(editing.list.modelPosition(ofShown: DocumentPosition(index: 0, offset: 5)) == DocumentPosition(index: 0, offset: 4))
    }

    /// A caret or a range in another document with the same blocks (one holding the space the view's model lacks, or the
    /// view's own) lands at the same text where the block shows it.
    @Test
    func aPlaceFromAnotherDocumentLandsWhereItsTextShows() throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        var typed = editing.document
        let typedIn = typed.replaceText(in: 3..<3, ofLeaf: 0, with: " ")
        try #require(typedIn)
        // The keyboard free, which the view takes only then.
        editing.window.makeFirstResponder(nil)
        editing.controller.focus(at: DocumentPosition(index: 0, offset: 8), in: editing.document)
        #expect(editing.focused === Self.view(editing, leaf: 0) && editing.focused?.selectedRange() == NSRange(location: 9, length: 0))
        editing.window.makeFirstResponder(nil)
        editing.controller.focus(at: DocumentPosition(index: 0, offset: 4), in: typed)
        #expect(editing.focused?.selectedRange() == NSRange(location: 4, length: 0))
        editing.controller.select(from: DocumentPosition(index: 0, offset: 9), to: DocumentPosition(index: 0, offset: 12), in: typed)
        #expect(editing.focused?.selectedRange() == NSRange(location: 9, length: 3))
    }

    /// A document shown with the caret's block (a save read back as other blocks, a reload after a save) keeps the caret at
    /// its text in a block that showed a blank the file doesn't hold: one the model held, or one only the block showed
    /// (past what a commit takes back).
    @Test
    func aReloadKeepsTheCaretAtItsText() {
        let unsaved = Editing("abc\ndef ghi\n\nNext.\n")
        defer { unsaved.close() }
        unsaved.place(0, 3)
        unsaved.type(" ")
        unsaved.place(0, 9)
        unsaved.list.setDocument(MarkdownSerializer.serialize(unsaved.document).document)
        #expect(unsaved.focused?.string == "abc def ghi")
        #expect(unsaved.focused?.selectedRange() == NSRange(location: 8, length: 0))

        let saved = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { saved.close() }
        saved.place(0, 9)
        saved.list.setDocument(saved.document)
        #expect(saved.focused?.string == "abc def ghi")
        #expect(saved.focused?.selectedRange() == NSRange(location: 8, length: 0))
    }

    /// A commit takes the view's model text for each block where it holds blanks the committed document lacks, and only
    /// then: a block whose texts differ otherwise is left as the committed document has it.
    @Test
    func aCommitTakesTheModelsBlanksOnly() throws {
        let editing = Editing("abc\ndef ghi\n\nNext.\n\nabc\ndef\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        editing.place(2, 3)
        editing.type(" ")
        let written = MarkdownSerializer.serialize(editing.document).document
        var taken = written
        editing.list.takeModelText(into: &taken)
        #expect(PlainTextProjection.text(of: taken.content(at: 2)) == "abc  def")
        #expect(PlainTextProjection.text(of: taken.content(at: 0)) == "abc  def ghi")
        // The block both hold alike stays as written.
        if case .source = taken.leaves[1].body {} else {
            Issue.record("leaf 1 was taken: \(taken.leaves[1].body)")
        }

        var other = written
        let typedIn = other.replaceText(in: 0..<1, ofLeaf: 0, with: "X")
        try #require(typedIn)
        let before = other
        editing.list.takeModelText(into: &other)
        #expect(PlainTextProjection.text(of: other.content(at: 0)) == PlainTextProjection.text(of: before.content(at: 0)))
        #expect(PlainTextProjection.text(of: other.content(at: 2)) == "abc  def")
    }

    /// A block selected whole takes in all it shows: Bold covers its last character, and find counts it whole.
    @Test
    func aBlockSelectedWholeTakesInAllItShows() {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.list.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        #expect(editing.list.findSelectedRange(orLastCaret: true) == NSRange(location: 0, length: 11))
        editing.list.formatInline(.bold)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes).hasPrefix("**abc\ndef ghi**\n"))
    }

    /// Bold from inside a block too long for a commit to take its blanks back (`takesWithin`) starts where the selection
    /// does in what it shows, past the space a save dropped: the command reads the shown text of the blocks it covers.
    @Test
    func aFormatFromALongBlockCountsInWhatItShows() {
        let tail = String(repeating: "y", count: BlockListView.takesWithin)
        let editing = Self.droppedSpace("abc\ndef " + tail + "\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        #expect(Self.view(editing, leaf: 0)?.string.hasPrefix("abc  def ") == true)
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.formatInline(.bold)
        let written = String(utf8: MarkdownSerializer.serialize(editing.document).bytes)
        #expect(written.hasPrefix("abc\n**def y"))
        #expect(written.hasSuffix("y**\n\n**Ne**xt.\n"))

        // Its last character, which past the dropped space is past the end of the model's text.
        let last = Self.droppedSpace("abc\ndef " + tail + "\n\nNext.\n", leaf: 0)
        defer { last.close() }
        let end = (Self.view(last, leaf: 0)?.string as NSString?)?.length ?? 0
        last.list.select(anchor: DocumentPosition(index: 0, offset: end - 1), focus: DocumentPosition(index: 0, offset: end))
        last.list.formatInline(.bold)
        #expect(String(utf8: MarkdownSerializer.serialize(last.document).bytes).hasSuffix("yy**y**\n\nNext.\n"))
    }

    /// A commit takes back the blanks of at most so many blocks, none past a length: each one taken is written afresh at
    /// every save.
    @Test
    func aCommitTakesBackOnlySoMuch() throws {
        let long = String(repeating: "x", count: BlockListView.takesWithin)
        let lines = (0..<(BlockListView.takesAtMost + 2)).map { "line \($0)\nnext" }
        let editing = Editing(([long + "\nend"] + lines).joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        var model = editing.document
        for leaf in 0..<model.leaves.count {
            let text = PlainTextProjection.text(of: model.content(at: leaf)) as NSString
            let breakAt = leaf == 0 ? (long as NSString).length : text.range(of: " next").location
            _ = model.replaceText(in: breakAt..<breakAt, ofLeaf: leaf, with: " ")
        }
        editing.list.document = model
        var written = MarkdownSerializer.serialize(model).document
        #expect(editing.list.takeModelText(into: &written))
        let taken = (0..<written.leaves.count).filter { leaf in
            written.leaves[leaf].summary.displayLength == model.leaves[leaf].summary.displayLength
        }
        // Not the long paragraph; the blocks after it, as many as are looked at.
        #expect(!taken.contains(0))
        #expect(taken == Array(1..<BlockListView.takesAtMost))
    }

    /// Text a service or an assistive app puts over a block selected whole replaces all it shows after a save, a block too
    /// long for a commit to take its blank back included: the session's document, which the commit lands in, lacks it.
    @Test(arguments: [false, true])
    func textPutOverABlockSelectedWholeAfterASaveReplacesIt(long: Bool) throws {
        let first = long ? String(repeating: "abcd ", count: BlockListView.takesWithin / 5 + 1) + "end" : "abc"
        let editing = Editing(first + "\ndef ghi\n\nNext.\n")
        defer { editing.close() }
        var session = editing.document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(0, (first as NSString).length)
        editing.type(" ")
        // The save: the session's document re-based without the blank, the view's keeping it.
        session = MarkdownSerializer.serialize(session).document
        editing.list.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        #expect(editing.list.insertOverSelection("Replaced text"))
        #expect(PlainTextProjection.text(of: session.content(at: 0)) == "Replaced text")
    }

    /// `markdown` parsed, its first block measured `short` units short of its text, as the parse-time estimate
    /// (`InlineMeasure`) can measure one.
    private static func measuredShort(_ markdown: String, by short: Int) -> MarkdownDocument {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        var leaf = document.leaves[0]
        leaf.summary.displayLength -= short
        document.leaves[0] = leaf
        return document
    }

    /// A block the parser measured short of its text ends where it shows: ⇧← into it from the next block and Delete join
    /// the two, and a point below it is at its end.
    @Test
    func aBlockMeasuredShortOfItsTextEndsWhereItShows() throws {
        let editing = Editing("")
        defer { editing.close() }
        editing.list.setDocument(Self.measuredShort("Hello[^1] world\n\nNext.\n", by: 2))
        try #require(editing.document.leaves[0].summary.displayLength < editing.text(0).utf16.count)
        let below = try #require(Self.view(editing, leaf: 0)).frameInList.maxY + 1
        #expect(editing.list.position(at: NSPoint(x: 100, y: below)) == DocumentPosition(index: 0, offset: 15))
        editing.place(1, 0)
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.list.selection?.focus == DocumentPosition(index: 0, offset: 15))
        editing.list.deleteSelection(named: "Delete")
        #expect(editing.text(0) == "Hello[^1] worldNext.")
    }

    /// In a block the parser measured short of its text, a document position counts in its content: ⌘/'s place, a
    /// reload's caret, a caret carried from another document, and a search's match stay where they were.
    @Test
    func aPlaceInABlockMeasuredShortOfItsTextCountsInItsContent() throws {
        let markdown = "Claim.[^1] More text\n\nNext.\n"
        let editing = Editing("")
        defer { editing.close() }
        editing.list.setDocument(Self.measuredShort(markdown, by: 2))
        try #require(editing.document.leaves[0].summary.displayLength < 20)
        editing.place(0, 20)
        #expect(editing.controller.shownPlace()?.position == DocumentPosition(index: 0, offset: 20))
        editing.list.setDocument(Self.measuredShort(markdown, by: 2).adoptingIdentities(from: editing.document))
        #expect(editing.focused?.selectedRange() == NSRange(location: 20, length: 0))
        editing.window.makeFirstResponder(nil)
        editing.controller.focus(at: DocumentPosition(index: 0, offset: 19), in: editing.document)
        #expect(editing.focused?.selectedRange() == NSRange(location: 19, length: 0))
        // A workspace search's match at its end, `text`.
        editing.controller.select(from: DocumentPosition(index: 0, offset: 16), to: DocumentPosition(index: 0, offset: 20), in: editing.document)
        #expect(editing.focused?.selectedRange() == NSRange(location: 16, length: 4))
    }

    /// A search's match that maps to one place (a table row's bytes, a link's destination) beside a blank the view's
    /// model holds and the session's doesn't is a caret there, not a selection of the blank.
    @Test
    func aMatchAtOnePlaceBesideABlankIsACaret() {
        let editing = Editing("abc\ndef ghi\n\nNext.\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        let written = MarkdownSerializer.serialize(editing.document).document
        editing.controller.select(from: DocumentPosition(index: 0, offset: 3), to: DocumentPosition(index: 0, offset: 3), in: written)
        #expect(editing.focused?.selectedRange().length == 0)
    }

    /// Redo puts back the caret or selection the person had as they undid, in a block the step left as it was, which
    /// still shows the space: at the same text, not a unit before it.
    @Test(arguments: [false, true])
    func redoPutsThePlaceBackWhereItsBlockShowsIt(selecting: Bool) throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        editing.place(1, 0)
        editing.type("X")
        editing.place(0, 9)
        if selecting {
            try #require(editing.focused).setSelectedRange(NSRange(location: 9, length: 3))
        }
        editing.controller.undoManager.undo()
        editing.controller.undoManager.redo()
        let view = try #require(editing.focused)
        #expect(view === Self.view(editing, leaf: 0) && view.string == "abc  def ghi")
        #expect(view.selectedRange() == NSRange(location: 9, length: selecting ? 3 : 0))
    }

    /// Writing Tools' lines for text after the space start where the block shows that text.
    @Test
    func writingToolsLinesAreWhereTheTextShows() throws {
        let editing = Self.droppedSpace("abc\ndef ghi\n\nNext.\n", leaf: 0)
        defer { editing.close() }
        let view = try #require(Self.view(editing, leaf: 0))
        let layoutManager = try #require(view.layoutManager)
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: 9, length: 3), actualCharacterRange: nil)
        let drawn = layoutManager.boundingRect(forGlyphRange: glyphs, in: try #require(view.textContainer))
        let shown = editing.list.canvas.convert(drawn.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y), from: view)
        let rects = editing.list.writingToolsLineRects(for: NSRange(location: 8, length: 3))
        #expect(rects.count == 1 && abs((rects.first?.minX ?? 0) - shown.minX) < 0.5)
    }
}
