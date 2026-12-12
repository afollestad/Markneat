import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Keys whose caret would land where none can go (a divider, rendered HTML) leave it in a block that takes it, so typing
/// goes on rather than nowhere.
extension EditorWindowTests {
    nonisolated private static let html = "<p align=\"center\"><b>Hi</b> there</p>"

    /// fn-Delete in the empty paragraph Return made above a divider takes it back, as the divider can't take the caret:
    /// the file is as it was, and the caret is back where Return was pressed.
    @Test(arguments: ["Intro\n\n---\n\nAfter\n", "Intro\n\n---\n"])
    func forwardDeleteBeforeADividerPutsTheCaretBack(_ markdown: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.markdown == markdown)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 5))
        editing.type("x")
        #expect(editing.text(0) == "Introx")
    }

    /// With no block before the divider, the caret goes on past it.
    @Test
    func forwardDeleteBeforeADividerStartingTheDocumentGoesPastIt() {
        let editing = Editing("Intro\n\n---\n\nAfter\n")
        defer { editing.close() }
        editing.list.engine.commitEdit(touching: 0) { $0.replaceContent(at: 0, with: .inline(.empty)) }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.document.leaves.map(\.kind) == [.thematicBreak, .paragraph])
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// Deleting selected blocks that stood right above a divider leaves the caret at the end of the block above it.
    @Test
    func deletingBlocksAboveADividerLeavesTheCaretAboveIt() {
        let editing = Editing("Intro.\n\nMiddle.\n\n---\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 1))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "Intro.\n\n---\n\nAfter.\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
    }

    /// ← or → over a selection Shift took into rendered HTML or a divider puts the caret at that end: in the HTML, which
    /// shows its source, or at the near end of the block beside the divider.
    @Test(arguments: [
        (true, true, DocumentPosition(index: 1, offset: 0)),
        (true, false, DocumentPosition(index: 1, offset: html.utf16.count)),
        (false, true, DocumentPosition(index: 0, offset: 6)),
        (false, false, DocumentPosition(index: 2, offset: 0))
    ])
    func collapsingASelectionAtABlockWithNoCaretLeavesOne(html isHTML: Bool, backward: Bool, caret: DocumentPosition) {
        let editing = Editing("Intro.\n\n\(isHTML ? Self.html : "---")\n\nAfter.\n")
        defer { editing.close() }
        editing.place(backward ? 2 : 0, 3)
        editing.press(backward ? #selector(NSResponder.moveUpAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.list.engine.selection != nil)
        editing.list.canvas.doCommand(by: backward ? #selector(NSResponder.moveLeft(_:)) : #selector(NSResponder.moveRight(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.caret == caret)
        #expect((editing.list.engine.revealedBlock == editing.document.leaves[1].id) == isHTML)
    }

    /// Code too large to show whole, which takes no caret.
    nonisolated static let hugeCode = "```\n" + (0..<2_500).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```"

    /// Beside a block too large to show whole, the caret goes to the side of it the selection ends on, and from inside it
    /// nowhere: never across the block, so with that side shown, the view stays where it is.
    @Test(arguments: [
        (DocumentPosition(index: 0, offset: 3), DocumentPosition(index: 1, offset: 0), false, DocumentPosition(index: 0, offset: 6)),
        (DocumentPosition(index: 2, offset: 3), DocumentPosition(index: 1, offset: Int.max), true, DocumentPosition(index: 2, offset: 0)),
        (DocumentPosition(index: 1, offset: 400), DocumentPosition(index: 1, offset: 410), false, nil)
    ])
    func collapsingASelectionAtAHugeBlockStaysOnItsSide(
        anchor: DocumentPosition,
        focus: DocumentPosition,
        backward: Bool,
        caret: DocumentPosition?
    ) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\nAfter.\n")
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
        let end = DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1))
        editing.list.engine.reveal(editing.list.engine.index.firstItem(ofLeaf: anchor.index))
        editing.list.engine.select(anchor: anchor, focus: focus.offset == Int.max ? end : focus)
        let shown = editing.list.contentView.bounds.minY
        editing.list.canvas.doCommand(by: backward ? #selector(NSResponder.moveLeft(_:)) : #selector(NSResponder.moveRight(_:)))
        #expect(editing.list.engine.selection == nil)
        #expect(editing.caret == caret)
        #expect(editing.list.contentView.bounds.minY == shown)
    }

    /// ⇧↓ over a block too large to show whole, then →, puts the caret after it, where the selection ends; ⇧↑ then ←,
    /// before it.
    @Test(arguments: [false, true])
    func shiftingOverAHugeBlockThenCollapsingLandsBesideIt(upward: Bool) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\nAfter.\n")
        defer { editing.close() }
        editing.place(upward ? 2 : 0, 3)
        editing.press(upward ? #selector(NSResponder.moveUpAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:)))
        let edge = upward ? 0 : editing.list.engine.length(ofLeaf: 1)
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 1, offset: edge))
        editing.list.canvas.doCommand(by: upward ? #selector(NSResponder.moveLeft(_:)) : #selector(NSResponder.moveRight(_:)))
        #expect(editing.caret == (upward ? DocumentPosition(index: 0, offset: 6) : DocumentPosition(index: 2, offset: 0)))
    }

    /// A divider beside a block too large to show whole sends the caret to its other side, not past the huge block:
    /// ← after ⇧↑ onto it, and fn-Delete in an empty paragraph between the two.
    @Test(arguments: [false, true])
    func aDividerBesideAHugeBlockSendsTheCaretToItsOtherSide(forwardDelete: Bool) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\n---\n\nAfter.\n")
        defer { editing.close() }
        if forwardDelete {
            editing.list.engine.commitEdit(touching: 2) { $0.insert([(kind: .paragraph, content: .inline(.empty))], at: 2, containers: .root) }
            editing.place(2, 0)
            editing.press(#selector(NSResponder.deleteForward(_:)))
        } else {
            editing.place(3, 3)
            editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
            #expect(editing.list.engine.selection?.focus == DocumentPosition(index: 2, offset: 0))
            editing.list.canvas.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        }
        #expect(editing.document.leaves.count == 4)
        #expect(editing.caret == DocumentPosition(index: 3, offset: 0))
    }

    /// Backspace in an empty paragraph after a block too large to show whole never sends the caret across it: the
    /// paragraph goes, the caret going to the start of the block after, and with none after, it stays, the view still.
    @Test(arguments: [true, false])
    func backspaceAfterAHugeBlockStaysOnItsSide(blockAfter: Bool) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n" + (blockAfter ? "\nAfter.\n" : ""))
        defer { editing.close() }
        editing.list.engine.commitEdit(touching: 2) { $0.insert([(kind: .paragraph, content: .inline(.empty))], at: 2, containers: .root) }
        editing.place(2, 0)
        let shown = editing.list.contentView.bounds.minY
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 3)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
        #expect(editing.list.contentView.bounds.minY == shown)
    }

    /// An empty heading after a block too large to show whole, with no block after, becomes a paragraph on Backspace,
    /// where the caret stays, rather than beep and keep writing `##`.
    @Test
    func backspaceInAnEmptyHeadingAfterAHugeBlockMakesItAParagraph() {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n")
        defer { editing.close() }
        editing.list.engine.commitEdit(touching: 2) {
            $0.insert([(kind: .heading(level: 2, style: .atx(closed: false)), content: .inline(.empty))], at: 2, containers: .root)
        }
        editing.place(2, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 3)
        #expect(editing.document.leaves[2].kind == .paragraph)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
    }

    /// A click on a block too large to show whole leaves an empty selection there, which a paste can't go in: it changes
    /// nothing, rather than landing in a block beside it.
    @Test
    func aPasteAfterAClickOnAHugeBlockChangesNothing() throws {
        let markdown = "Intro.\n\n\(Self.hugeCode)\n\nAfter.\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("Some **bold** text", forType: .string)
        let frame = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock.frameInList)
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: frame.midX, y: frame.minY + 20), to: nil))
        #expect(editing.list.engine.selection != nil)
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == markdown)
    }

    /// Return on selected rendered HTML edits it: its source shows, the caret at its end, rather than the block after it.
    @Test
    func returnOnSelectedHTMLEditsIt() {
        let editing = Editing("Intro.\n\n\(Self.html)\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 1))
        editing.list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: Self.html.utf16.count))
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[1].id)
    }

    /// Backspace in an empty paragraph after rendered HTML, which it can't join, shows the HTML's source for the caret
    /// only once the paragraph's gone: refused (the file reloaded under it), the HTML stays as it shows.
    @Test
    func aRefusedBackspaceAfterHTMLLeavesItRendered() {
        let editing = Editing("Intro.\n\n\(Self.html)\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.commitEdit(touching: 2) { $0.insert([(kind: .paragraph, content: .inline(.empty))], at: 2, containers: .root) }
        editing.place(2, 0)
        editing.controller.commit = { _, _ in nil }
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.list.engine.revealedBlock == nil)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))

        editing.controller.commit = nil
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 3)
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[1].id)
        #expect(editing.caret == DocumentPosition(index: 1, offset: Self.html.utf16.count))
    }
}
