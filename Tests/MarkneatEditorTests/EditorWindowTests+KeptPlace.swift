import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The selection in the block that last had the keyboard, kept once that block's view is pooled or shown afresh: where
/// a search from the find bar goes on from, and where the keyboard comes back to after Quick Open.
extension EditorWindowTests {
    private static func paragraphs(_ count: Int) -> String {
        (0..<count).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n") + "\n"
    }

    /// Selects backwards in leaf 1 (from offset 6 to 1) with the find bar showing, then clicks into the bar's field: the
    /// bar takes no selection from the document then, as ⌘F showing it does (`selectFound`, which keeps its block).
    private static func selectThenFind(_ editing: Editing) throws {
        try Self.focusFindBar(editing)
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 6), focus: DocumentPosition(index: 1, offset: 1))
        try #require(editing.focused != nil)
        let bar = try #require(editing.list.findBarView)
        let search = try #require(Self.firstView(NSTextField.self, in: bar))
        try #require(editing.window.makeFirstResponder(search))
        try #require(editing.list.engine.selection == nil)
    }

    /// A search from the find bar goes on from the selection in the block that last had the keyboard once that block has
    /// scrolled away and its view is pooled, not from the top; and once it's gone, from the top.
    @Test
    func aSearchGoesOnFromASelectionScrolledAway() throws {
        let editing = Editing(Self.paragraphs(60))
        defer { editing.close() }
        let start = DocumentText(editing.document).start(ofLeaf: 1)
        try Self.selectThenFind(editing)
        editing.list.engine.scroll(toLeaf: 59)
        editing.list.engine.tileBlocks()
        #expect(Self.view(editing, leaf: 1) == nil)
        #expect(editing.list.findClient.firstSelectedRange == NSRange(location: start + 1, length: 5))
        #expect(editing.controller.lastCaret() == DocumentPosition(index: 1, offset: 1))

        // Another file's blocks share identities with this one's.
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer(Self.paragraphs(60))), keepingPlace: false)
        #expect(editing.list.findClient.firstSelectedRange == NSRange(location: 0, length: 0))
        #expect(editing.controller.lastCaret() == nil)
    }

    /// The selection is kept through a block shown afresh while the find bar has the keyboard (the file turning
    /// read-only), which would leave its view's caret at the text's end.
    @Test
    func aSearchGoesOnFromASelectionShownAfresh() throws {
        let editing = Editing("One two.\n\nThree four.\n")
        defer { editing.close() }
        let start = DocumentText(editing.document).start(ofLeaf: 1)
        try Self.selectThenFind(editing)
        editing.list.isEditable = false
        #expect(editing.list.findClient.firstSelectedRange == NSRange(location: start + 1, length: 5))
    }

    /// After Quick Open, the keyboard goes back to the selection its block had, once that block's view was pooled by a
    /// scroll or a reload (which found the block by identity below one added above it), without scrolling to it, its
    /// anchor where it was.
    @Test(arguments: [false, true])
    func theKeyboardComesBackToASelectionPooledMeanwhile(reloading: Bool) throws {
        let editing = Editing(Self.paragraphs(60))
        defer { editing.close() }
        try Self.selectThenFind(editing)
        let responder = try #require(Self.view(editing, leaf: 1))
        if reloading {
            let reloaded = MarkdownParser.parse(SourceBuffer("Added.\n\n" + Self.paragraphs(60))).adoptingIdentities(from: editing.document)
            editing.list.setDocument(reloaded)
        } else {
            editing.list.engine.scroll(toLeaf: 59)
            editing.list.engine.tileBlocks()
            #expect(Self.view(editing, leaf: 1) == nil)
        }
        let top = editing.list.engine.visibleTop
        editing.window.makeFirstResponder(nil)
        // Given the keyboard as Quick Open's give-back does: a view the pool gave back to the same block is returned as it is.
        let returned = editing.controller.keyboardReturn(for: responder)
        #expect(editing.window.makeFirstResponder(returned))
        #expect(editing.caret?.index == (reloading ? 2 : 1) && editing.focused?.selectedRange() == NSRange(location: 1, length: 5))
        #expect(editing.focused?.anchorLocation == 6)
        #expect(editing.list.engine.visibleTop == top)
    }

    /// Replace with nothing found (AppKit replaces the selected range) over a selection scrolled away replaces it once,
    /// leaving a caret after what replaced it, as for a selection that still shows: a second Replace puts its text in at
    /// that caret, taking nothing more; after a reload (a save read back), which lets go of that caret, the place from
    /// before the first doesn't come back (nothing is selected, as at the start).
    @Test(arguments: [false, true])
    func replacingASelectionScrolledAwayTakesItOnce(reloading: Bool) throws {
        let editing = Editing(Self.paragraphs(60))
        defer { editing.close() }
        try Self.selectThenFind(editing)
        editing.list.engine.scroll(toLeaf: 59)
        editing.list.engine.tileBlocks()
        let client = editing.list.findClient
        client.replaceCharacters(in: client.firstSelectedRange, with: "X")
        #expect(editing.text(1) == "PXaph 1 of filler text.")
        if reloading {
            editing.list.setDocument(editing.list.engine.document)
        }
        client.replaceCharacters(in: client.firstSelectedRange, with: "Y")
        #expect(editing.text(1) == (reloading ? "PXaph 1 of filler text." : "PXYaph 1 of filler text."))
    }

    /// A selection scrolled away shows again as its block scrolls back, the block the keyboard last had again: what
    /// find goes on from, and Replace replaces, shows selected, and the status bar counts it.
    @Test
    func aSelectionScrolledBackShowsAgain() throws {
        let editing = Editing(Self.paragraphs(60))
        defer { editing.close() }
        try Self.selectThenFind(editing)
        editing.list.engine.scroll(toLeaf: 59)
        editing.list.engine.tileBlocks()
        #expect(editing.controller.selectedWordCount() == nil)
        editing.list.engine.scroll(toLeaf: 0)
        editing.list.engine.tileBlocks()
        let view = try #require(Self.view(editing, leaf: 1))
        #expect(editing.list.engine.keyboardBlock === view)
        #expect(view.selectedRange() == NSRange(location: 1, length: 5) && view.anchorLocation == 6)
        #expect(editing.controller.selectedWordCount() == 1)
    }

    /// A match find selects while the find bar has the keyboard collapses a kept selection too, as it does one still
    /// showing: scrolled back, its block shows a caret, not the old selection beside the match.
    @Test
    func aMatchFoundCollapsesASelectionScrolledAway() throws {
        let editing = Editing(Self.paragraphs(60))
        defer { editing.close() }
        try Self.selectThenFind(editing)
        editing.list.engine.scroll(toLeaf: 59)
        editing.list.engine.tileBlocks()
        editing.list.engine.selectFound(Self.match("filler", inLeaf: 55, editing))
        editing.list.engine.scroll(toLeaf: 0)
        editing.list.engine.tileBlocks()
        #expect(Self.view(editing, leaf: 1)?.selectedRange() == NSRange(location: 1, length: 0))
    }

    /// What the view taking over from this one scrolls to: the caret on a line cut off at the top, not the top of a
    /// rendered block selected whole and scrolled into.
    @Test(arguments: [false, true])
    func aPlaceCutOffAtTheTopIsInViewOnlyOnALine(rendered: Bool) throws {
        let items = (0..<60).map { "<li>\($0)</li>" }.joined(separator: "\n")
        let text = rendered ? "<ul>\n\(items)\n</ul>" : String(repeating: "wrapped words ", count: 400)
        let editing = Editing("\(text)\n", height: 200)
        defer { editing.close() }
        let engine = editing.list.engine
        let place = DocumentPosition(index: 0, offset: rendered ? 0 : 1200)
        if rendered {
            engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        } else {
            engine.placeCaret(at: place)
        }
        func line() -> CaretLine {
            engine.caretLine(at: place, isEnd: false, engine.columnGeometry())
        }
        editing.list.scrollViewport(toY: line().top + 4)
        #expect(line().top < engine.visibleTop && line().bottom > engine.visibleTop)

        #expect(try #require(editing.controller.caretPlace(in: engine)).isInView == !rendered)
    }
}
