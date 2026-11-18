import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Places in a block showing spaces a save dropped (`BlockListView+ShownOffsets.swift`): the list's selection counts in
/// what the block shows, and what's found in the model's text (find, Writing Tools, a workspace search) is placed where
/// the block shows it.
extension EditorWindowTests {
    /// `markdown` with a space typed before leaf `leaf`'s first line break, which a save then drops from the model while
    /// the block keeps showing it.
    private static func droppedSpace(_ markdown: String, leaf: Int) -> Editing {
        let editing = Editing(markdown)
        editing.place(leaf, 3)
        editing.type(" ")
        readBackAsSaved(editing, leaf: leaf)
        return editing
    }

    private static func view(_ editing: Editing, leaf: Int) -> TextBlockView? {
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
