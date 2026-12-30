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

    /// Return at the end of an item's text makes the new item after the divider ending it, so Backspace there joins at the
    /// divider.
    @Test(arguments: ["- Intro\n\n  ---\n", "1. Intro\n\n   ---\n2. Next\n", "- Intro\n\n  ---\n\n  ---\n"])
    func backspaceInANewItemAfterADividerPutsTheCaretBack(_ markdown: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.map(\.kind).prefix(editing.caret?.index ?? 0).last == .thematicBreak)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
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

    nonisolated private static let aboveADivider = "Intro.\n\n| a |\n| - |\n| b |\n| c |\n\n---\n\nAfter.\n"

    /// `rows`: only the table's body rows.
    @Test(arguments: [(false, false), (false, true), (true, false)])
    func deletingATableAboveADividerWithTheListsSelectionLeavesTheCaretAboveIt(rows: Bool, cuts: Bool) {
        let editing = Editing(Self.aboveADivider)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        let undoManager = editing.controller.undoManager
        editing.list.engine.select(anchor: DocumentPosition(index: rows ? 3 : 1, offset: 0), focus: DocumentPosition(index: 4, offset: 1))
        if cuts {
            editing.list.engine.cutSelection()
        } else {
            editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        }
        let markdown = rows ? "Intro.\n\n| a |\n| - |\n\n---\n\nAfter.\n" : "Intro.\n\n---\n\nAfter.\n"
        let caret = rows ? DocumentPosition(index: 1, offset: 1) : DocumentPosition(index: 0, offset: 6)
        #expect(editing.markdown == markdown)
        #expect(editing.caret == caret)

        undoManager.undo()
        #expect(editing.markdown == Self.aboveADivider)
        #expect(editing.list.engine.selection != nil)
        undoManager.redo()
        #expect(editing.markdown == markdown)
        #expect(editing.caret == caret)
    }

    @Test
    func deletingATableAboveTheOnlyDividerGivesTheCanvasTheKeyboard() {
        let editing = Editing("| a |\n| - |\n| b |\n\n---\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 2, offset: 1))
        editing.list.window?.makeFirstResponder(nil)
        editing.list.engine.deleteSelection(named: "Delete")
        #expect(editing.caret == nil)
        #expect(editing.list.window?.firstResponder === editing.list.canvas)
    }

    enum Replacing: CaseIterable {
        case typing, pastingText, pressingReturn
    }

    /// What replaces a table above a divider goes in where it was, not in the block above, as one undo step.
    @Test(arguments: Replacing.allCases)
    func replacingATableAboveADividerGoesInWhereItWas(_ replacing: Replacing) {
        let editing = Editing(Self.aboveADivider)
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 4, offset: 1))
        switch replacing {
        case .typing:
            editing.list.typeOverSelection("x", event: nil)
        case .pastingText:
            let board = TestPasteboard()
            editing.list.pasteboard = board.pasteboard
            board.pasteboard.clearContents()
            board.pasteboard.setString("x", forType: .string)
            editing.list.engine.paste(asPlainText: true)
        case .pressingReturn:
            editing.list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        let isReturn = replacing == .pressingReturn
        #expect(editing.markdown == "Intro.\n\n\(isReturn ? "\n\n" : "x")\n\n---\n\nAfter.\n")
        #expect(editing.caret == (isReturn ? DocumentPosition(index: 2, offset: 0) : DocumentPosition(index: 1, offset: 1)))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.aboveADivider)
    }

    @Test
    func itemsPastedOverATableAboveADividerLeaveItInItsItem() {
        let editing = Editing("- a\n\n  | b |\n  | - |\n  | c |\n\n  ---\n- d\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 3, offset: 1))
        editing.list.engine.pasteFragment(DocumentFragment(markdown: "- p\n- q\n"), named: "Paste")
        #expect(editing.markdown == "- a\n\n  - p\n  - q\n\n  ---\n- d\n")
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

    /// Code too large to show whole, which shows in segments.
    nonisolated static let hugeCode = "```\n" + (0..<2_500).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```"

    /// A selection ending in a block too large to show whole collapses there, in the segment's view that shows its end.
    @Test(arguments: [
        (DocumentPosition(index: 0, offset: 3), DocumentPosition(index: 1, offset: 0), false, DocumentPosition(index: 1, offset: 0)),
        (DocumentPosition(index: 2, offset: 3), DocumentPosition(index: 1, offset: Int.max), true, DocumentPosition(index: 1, offset: Int.max))
    ])
    func collapsingASelectionInAHugeBlockLandsInIt(
        anchor: DocumentPosition,
        focus: DocumentPosition,
        backward: Bool,
        caret: DocumentPosition
    ) throws {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\nAfter.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        let segments = try #require(engine.segmented[editing.document.leaves[1].id])
        let end = DocumentPosition(index: 1, offset: engine.length(ofLeaf: 1))
        engine.select(anchor: anchor, focus: focus.offset == Int.max ? end : focus)
        editing.list.canvas.doCommand(by: backward ? #selector(NSResponder.moveLeft(_:)) : #selector(NSResponder.moveRight(_:)))
        let landed = caret.offset == Int.max ? end : caret
        #expect(engine.selection == nil)
        #expect(editing.caret == landed)
        let view = try #require(engine.host.keyboardView)
        #expect(engine.item(of: view) == engine.index.firstItem(ofLeaf: 1) + segments.segment(at: landed.offset))
    }

    /// ⇧↓ into a block too large to show whole takes its first line; ⇧↑, its last.
    @Test(arguments: [false, true])
    func shiftingIntoAHugeBlockTakesItsNearLine(upward: Bool) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\nAfter.\n")
        defer { editing.close() }
        editing.place(upward ? 2 : 0, 3)
        editing.press(upward ? #selector(NSResponder.moveUpAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:)))
        let focus = editing.list.engine.selection?.focus
        #expect(focus?.index == 1)
        let length = editing.list.engine.length(ofLeaf: 1)
        let lastLine = length - "let line2499 = 2499".utf16.count
        #expect(upward ? (focus?.offset ?? 0) >= lastLine : (focus?.offset ?? .max) <= "let line0 = 0".utf16.count)
    }

    /// A divider after a block too large to show whole sends the caret into it, as any block: ← after ⇧↑ onto the
    /// divider, and fn-Delete in an empty paragraph between the two, which goes.
    @Test(arguments: [false, true])
    func aDividerAfterAHugeBlockSendsTheCaretToItsEnd(forwardDelete: Bool) {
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
        #expect(editing.caret == DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1)))
    }

    /// Backspace in an empty paragraph or heading after a block too large to show whole takes it away, the caret going
    /// to the end of the huge block, in its last segment.
    @Test(arguments: [false, true])
    func backspaceInAnEmptyBlockAfterAHugeBlockGoesToItsEnd(heading: Bool) {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n")
        defer { editing.close() }
        let kind: LeafKind = heading ? .heading(level: 2, style: .atx(closed: false)) : .paragraph
        editing.list.engine.commitEdit(touching: 2) { $0.insert([(kind: kind, content: .inline(.empty))], at: 2, containers: .root) }
        editing.place(2, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.caret == DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1)))
    }

    /// A click in a block too large to show whole puts the caret there, where a paste goes in.
    @Test
    func aPasteAfterAClickInAHugeBlockGoesIn() throws {
        let editing = Editing("Intro.\n\n\(Self.hugeCode)\n\nAfter.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("PASTED", forType: .string)
        let frame = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock.frameInList)
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: frame.minX + 4, y: frame.minY + 20), to: nil))
        #expect(editing.list.engine.selection == nil)
        let caret = try #require(editing.caret)
        #expect(caret.index == 1)
        editing.list.engine.paste(asPlainText: false)
        #expect((editing.text(1) as NSString).substring(with: NSRange(location: caret.offset, length: 6)) == "PASTED")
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
