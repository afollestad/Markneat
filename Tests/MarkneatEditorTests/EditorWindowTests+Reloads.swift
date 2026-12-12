import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Reloads (the file changed on disk) landing in the middle of what the view is doing, views made afresh for the same
/// file, and what each block shows after an edit near it.
extension EditorWindowTests {
    /// A reload while a drag selects ends the drag: its start is a place in the blocks before, which the reloaded
    /// document may not have.
    @Test
    func aReloadDuringADragEndsIt() throws {
        let editing = Editing("One.\n\nTwo.\n\nThree.\n\nFour.\n")
        defer { editing.close() }
        try editing.drag(from: editing.point(3, 2), through: [editing.point(2, 1), editing.point(0, 2)]) {
            editing.list.setDocument(MarkdownParser.parse(SourceBuffer("One.\n")))
        }
        #expect(editing.list.engine.selection == nil)
        #expect(editing.document.leaves.count == 1)
    }

    /// A reload that keeps the anchor's block (a large file's rest arriving, a change elsewhere in the file) leaves the
    /// drag going on from that block, where it is now.
    @Test
    func aDragGoesOnFromItsBlockAcrossAReloadThatKeepsIt() throws {
        let editing = Editing("One.\n\nTwo.\n\nThree.\n\nFour.\n")
        defer { editing.close() }
        let old = editing.document
        let grown = MarkdownParser.parse(SourceBuffer("Zero.\n\nOne.\n\nTwo.\n\nThree.\n\nFour.\n")).adoptingIdentities(from: old)
        try editing.drag(from: editing.point(3, 2), through: [editing.point(2, 1), editing.point(1, 2)]) {
            editing.list.setDocument(grown)
        }
        let selection = try #require(editing.list.engine.selection)
        #expect(selection.anchor == DocumentPosition(index: 4, offset: 2))
        #expect(selection.focus.index < 4)
    }

    /// A reload that lands as an edit hands the keyboard off (where an input method turns the run loop) is shown whole:
    /// the rest of the edit's showing, made for the blocks before, stops, no undo step is left to put the edit's
    /// document back over the reload, and the caret isn't put in the edit's.
    @Test
    func aReloadAsAnEditHandsTheKeyboardOffIsShownWhole() {
        let hosted = Self.handingOff("Alpha.\n\nBeta.\n")
        let (window, list, controller) = (hosted.window, hosted.list, hosted.controller)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        window.onMove = { controller.show(Self.reloaded, generation: 2) }
        (window.firstResponder as? TextBlockView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(list.engine.document?.leaves.count == 4)
        #expect(!controller.undoManager.canUndo)
        // Not where the join met in the edit's document.
        #expect(list.engine.caretPosition() == nil)
        Self.expectTiled(list)
    }

    /// The same as undo shows its step: the history goes once the step is over (forgetting it in the middle would
    /// throw), with no redo left to put the undone document back over the reload, and nothing selected again from the
    /// document before it (the caret's view was on its way to the pool, so the reload left the canvas the keyboard).
    @Test
    func aReloadAsUndoHandsTheKeyboardOffLeavesNoRedo() {
        let hosted = Self.handingOff("Alpha.\n\nBeta.\n")
        let (window, list, controller) = (hosted.window, hosted.list, hosted.controller)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        (window.firstResponder as? TextBlockView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(list.engine.document?.leaves.count == 1)
        window.onMove = { controller.show(Self.reloaded, generation: 2) }
        list.undo()
        #expect(list.engine.document?.leaves.count == 4)
        #expect(!controller.undoManager.canUndo)
        #expect(!controller.undoManager.canRedo)
        #expect(list.engine.caretPosition() == nil)
        Self.expectTiled(list)
    }

    /// The same as undo puts back a step made of two (a key over a selection: the delete, then the split): the second
    /// puts back nothing over the reload.
    @Test
    func aReloadAsUndoShowsPartOfAStepStopsTheRest() {
        let hosted = Self.handingOff("Alpha beta.\n\nGamma delta.\n")
        let (window, list, controller) = (hosted.window, hosted.list, hosted.controller)
        defer { window.close() }
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 5))
        list.canvas.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(list.engine.document?.leaves.count == 2)
        window.onMove = { controller.show(Self.reloaded, generation: 2) }
        list.undo()
        #expect(list.engine.document?.leaves.count == 4)
        #expect(!controller.undoManager.canUndo)
        #expect(!controller.undoManager.canRedo)
        Self.expectTiled(list)
    }

    /// The same as an edit's scattered runs are shown one at a time (Replace All): the runs after the reload are left
    /// be, rather than shown over it.
    @Test
    func aReloadAsScatteredRunsAreShownLeavesTheRestBe() {
        let hosted = Self.handingOff("Alpha x.\n\nMiddle.\n\nOmega x.\n")
        let (window, list, controller) = (hosted.window, hosted.list, hosted.controller)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        window.onMove = { controller.show(Self.reloaded, generation: 2) }
        list.engine.commitEdit(changing: [0, 2]) { document in
            for leaf in [0, 2] {
                document.replaceText(in: 6..<7, ofLeaf: leaf, with: "y")
            }
        }
        #expect(list.engine.document?.leaves.count == 4)
        #expect(list.engine.mounted[0]?.view.textBlock.string == "One.")
        Self.expectTiled(list)
    }

    /// Undo goes through whichever view shows the file now: a view made afresh at the same generation (source mode and
    /// back, nothing changed) shows the step put back, and the view that recorded it is left be.
    @Test
    func undoReachesTheViewShowingTheFileNow() {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.controller.adopt(generation: 1)
        editing.place(0, 5)
        editing.type("!")
        editing.controller.detach(editing.list.engine)
        let next = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        editing.window.contentView = next
        next.isEditable = true
        next.setDocument(editing.document)
        editing.window.layoutIfNeeded()
        editing.controller.adopt(generation: 1)
        editing.controller.attach(next.engine)
        next.undo()
        #expect(next.engine.document.map { PlainTextProjection.text(of: $0.content(at: 0)) } == "Hello")
        #expect(next.engine.mounted[0]?.view.textBlock.string == "Hello")
        #expect(editing.text(0) == "Hello!")
    }

    /// A text size that makes a table wider than the column leaves the row with the caret in its own view until the
    /// caret leaves it: moving the row into a sideways-scrolling host would take the keyboard, and a composition, with it.
    @Test
    func theCaretsTableRowKeepsItsViewAsTheTableOutgrowsTheColumn() throws {
        let editing = Editing("| Fruit name | Count | Notes |\n| --- | --- | --- |\n| Apples | 3 | Crisp |\n")
        defer { editing.close() }
        #expect(editing.list.engine.mounted[2]?.view.textBlock.host == nil)
        editing.place(2, 2)
        let view = try #require(editing.focused)
        editing.list.setTheme(EditorTheme(textSize: 40, accent: Self.accent))
        #expect(editing.list.engine.mounted[0]?.view.textBlock.host != nil)
        #expect(editing.list.engine.mounted[2]?.view.textBlock === view)
        #expect(editing.focused === view)
        editing.type("x")
        #expect(editing.text(2).hasPrefix("Apxples"))
    }

    /// The block after one an edit took out of a quote starts a quote bar of its own, rather than keeping the one it
    /// continued.
    @Test
    func theBlockAfterAnEditShowsItsNewPlaceInItsContainers() throws {
        let editing = Editing("> One.\n>\n> Two.\n")
        defer { editing.close() }
        #expect(editing.list.engine.mounted[1]?.continues == [true])
        editing.place(0, 0)
        editing.list.engine.applyBlockStyle(.quote)
        #expect(editing.document.leaves[0].containers.isEmpty)
        let below = try #require(editing.list.engine.mounted[1])
        #expect(below.continues == [false])
        #expect(below.opens == [true])
    }

    /// fn-Delete in the empty block ⇧Return then Return made, or Backspace at the start of the block after it, takes the
    /// Return back, hard break and all, and the block it was pressed in shows the break again (above an item's nested
    /// items too, which the new item went after), so typing there keeps it.
    @Test
    func takingASplitBackShowsTheBlockItWasPressedIn() {
        let forward = Editing("abc\n\nnext\n")
        defer { forward.close() }
        forward.place(0, 3)
        forward.press(#selector(NSResponder.insertLineBreak(_:)))
        forward.press(#selector(NSResponder.insertNewline(_:)))
        forward.press(#selector(NSResponder.deleteForward(_:)))
        #expect(forward.list.engine.mounted[0]?.view.textBlock.string == forward.text(0))
        forward.place(0, 1)
        forward.type("x")
        #expect(forward.text(0) == "axbc\u{2028}")

        let nested = Editing("- abc\n  - child\n\nnext\n")
        defer { nested.close() }
        nested.place(0, 3)
        nested.press(#selector(NSResponder.insertLineBreak(_:)))
        nested.press(#selector(NSResponder.insertNewline(_:)))
        #expect(nested.caret == DocumentPosition(index: 2, offset: 0))
        nested.place(3, 0)
        nested.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(nested.document.leaves.count == 3)
        #expect(nested.list.engine.mounted[0]?.view.textBlock.string == nested.text(0))
        nested.place(0, 1)
        nested.type("x")
        #expect(nested.text(0) == "axbc\u{2028}")
    }
}

extension EditorWindowTests {
    /// What the file reads as once changed on disk, in the tests above.
    fileprivate static let reloaded = MarkdownParser.parse(SourceBuffer("One.\n\nTwo.\n\nThree.\n\nFour.\n"))

    /// An editable list over `markdown` in a window that hands the keyboard off through `HandoffWindow`, with its
    /// controller.
    fileprivate struct HandingOff {
        let window: HandoffWindow
        let list: BlockListView
        let controller: EditorController
    }

    fileprivate static func handingOff(_ markdown: String) -> HandingOff {
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: accent))
        let window = HandoffWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        list.isEditable = true
        let controller = EditorController()
        controller.attach(list.engine)
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        window.layoutIfNeeded()
        list.tile()
        return HandingOff(window: window, list: list, controller: controller)
    }
}

/// A window that runs `onMove` once, at the next keyboard move: where an input method turns the run loop as the
/// keyboard is handed off, and whatever waits for it lands there (a reload, undo forgotten).
final class HandoffWindow: NSWindow {
    var onMove: (() -> Void)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let move = onMove
        onMove = nil
        move?()
        return super.makeFirstResponder(responder)
    }
}
