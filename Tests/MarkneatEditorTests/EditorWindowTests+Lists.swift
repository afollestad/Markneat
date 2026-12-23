import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// Lists and quotes in the rendered view: their keys, the Markdown typed at a paragraph's start, task boxes, the numbers
/// ordered lists show, and moving blocks by key and by handle.
extension EditorWindowTests {
    @Test
    func returnTwiceLeavesTheList() {
        let editing = Editing("- a\n")
        defer { editing.close() }
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.markdown == "- a\n-\n")
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves[1].containers.isEmpty)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.type("x")
        #expect(editing.markdown == "- a\n\nx\n")
    }

    /// Mid-list, the empty paragraph left has no Markdown, and the list reads as one, until it's typed in.
    @Test
    func returnTwiceMidListCutsTheListOnceTyped() {
        let editing = Editing("1. a\n2. b\n")
        defer { editing.close() }
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves[0].containers.listItem?.listID == editing.document.leaves[2].containers.listItem?.listID)
        editing.type("x")
        #expect(editing.markdown == "1. a\n\nx\n\n2. b\n")
        #expect(editing.document.leaves[0].containers.listItem?.listID != editing.document.leaves[2].containers.listItem?.listID)
    }

    /// Backspace at a list's first item's start takes its box first, then its marker, its text staying put; undo puts
    /// each back. At a later item's, it joins the line before, as Notes does.
    @Test
    func backspaceAtAnItemsStartTakesItsMarker() {
        let editing = Editing("- [ ] task\n- b\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "- task\n- b\n")
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "task\n\n- b\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "- [ ] task\n- b\n")

        // Right after a Return that cut the item's text, that joins it back.
        let split = Editing("- ab\n")
        defer { split.close() }
        split.place(0, 1)
        split.press(#selector(NSResponder.insertNewline(_:)))
        #expect(split.markdown == "- a\n- b\n")
        split.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(split.markdown == "- ab\n")
        // And after one at the end of the block above, which pushed nothing down.
        let below = Editing("para\n\n- item\n")
        defer { below.close() }
        below.place(0, Int.max)
        below.press(#selector(NSResponder.insertNewline(_:)))
        below.place(2, 0)
        below.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(below.markdown == "para\n\n\n\nitem\n")
    }

    @Test
    func tabAndShiftTabMoveAnItemALevel() {
        let editing = Editing("- a\n- b\n")
        defer { editing.close() }
        editing.place(1, 1)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.markdown == "- a\n  - b\n")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 1))
        editing.press(#selector(NSResponder.insertBacktab(_:)))
        #expect(editing.markdown == "- a\n- b\n")
        // The list's first item has no item to go into.
        editing.place(0, 0)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.markdown == "- a\n- b\n")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "- a\n  - b\n")
    }

    /// ⇧Tab over several nested items makes them the items after their parent, in order; Tab over a long list nests
    /// all but its first in it; undo and redo show each step as a fresh view would.
    @Test
    func shiftingManyItemsMovesThemTogether() throws {
        let editing = Editing("- P\n  - x1\n  - x2\n  - x3\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 3))
        editing.list.canvas.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        #expect(editing.markdown == "- P\n- x1\n- x2\n- x3\n")
        #expect(editing.list.engine.blockSelection?.range == 1..<4)

        let long = Editing((1...300).map { "- item \($0)" }.joined(separator: "\n") + "\n", height: 300)
        defer { long.close() }
        long.list.selectAll()
        long.list.canvas.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(long.markdown.hasPrefix("- item 1\n  - item 2\n  - item 3\n"))
        #expect(long.markdown.hasSuffix("  - item 300\n"))
        long.controller.undoManager.undo()
        #expect(long.markdown.hasPrefix("- item 1\n- item 2\n"))
        long.controller.undoManager.redo()
        #expect(long.markdown.hasSuffix("  - item 300\n"))
    }

    /// A swipe takes the item it lands on, wherever the caret is, or every selected item when the selection holds it.
    @Test
    func aSwipeShiftsTheItemUnderItOrTheSelectionHoldingIt() {
        let editing = Editing("1. a\n2. b\n3. c\n4. d\n\nPara\n")
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(4, 1)
        #expect(engine.shiftItems(atLeaf: 1, outward: false))
        #expect(editing.markdown == "1. a\n   1. b\n2. c\n3. d\n\nPara\n")
        #expect(editing.caret == DocumentPosition(index: 4, offset: 1))
        #expect(!engine.shiftItems(atLeaf: 0, outward: false))
        #expect(!engine.shiftItems(atLeaf: 4, outward: false))

        engine.selectBlocks(BlockSelection(anchor: 2, focus: 3))
        #expect(engine.shiftItems(atLeaf: 3, outward: false))
        #expect(editing.markdown == "1. a\n   1. b\n   2. c\n   3. d\n\nPara\n")
        #expect(engine.blockSelection?.range == 2..<4)

        engine.selectBlocks(BlockSelection(anchor: 4, focus: 4))
        #expect(engine.shiftItems(atLeaf: 3, outward: true))
        #expect(editing.markdown == "1. a\n   1. b\n   2. c\n2. d\n\nPara\n")
        #expect(engine.blockSelection?.range == 4..<5)

        // A swipe never takes an item out of its list, even beside one it would move.
        #expect(!engine.shiftItems(atLeaf: 3, outward: true))
        engine.selectBlocks(BlockSelection(anchor: 2, focus: 3))
        #expect(!engine.shiftItems(atLeaf: 2, outward: true))
        #expect(editing.markdown == "1. a\n   1. b\n   2. c\n2. d\n\nPara\n")

        let quoted = Editing("> - a\n")
        defer { quoted.close() }
        #expect(!quoted.list.engine.shiftItems(atLeaf: 0, outward: true))
        #expect(quoted.markdown == "> - a\n")
    }

    /// Items apart change apart: an ordered list's numbers follow in each place, as a fresh view would show them, not
    /// only in the last place changed.
    @Test
    func shiftingItemsApartRenumbersEachList() {
        let editing = Editing("1. a\n   1. x\n   2. y\n2. b\n\nPara\n\n- c\n  - z\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 6))
        editing.list.canvas.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        // `b` and `c` are top-level items in the selection, so they leave their lists.
        #expect(editing.markdown.hasPrefix("1. a\n2. x\n3. y\n\nb\n"))
        let markers = editing.list.canvas.chrome.compactMap { chrome -> String? in
            if case .marker(let text, _, _) = chrome, text.hasSuffix(".") {
                return text
            }
            return nil
        }
        #expect(markers.sorted() == ["1.", "2.", "3."])
    }

    /// A list cut or joined relabels its items past the empty paragraph Return twice leaves, which the edit shows no
    /// differently, so the blocks shown afresh stop at it: the items past it still show the numbers of the list they're
    /// in now, through the edits after.
    @Test
    func itemsPastAnEmptyParagraphShowTheirListsNumbersAfterACutOrAJoin() {
        func markers(_ editing: Editing) -> [Int] {
            editing.list.canvas.chrome.compactMap { chrome -> Int? in
                if case .marker(let text, _, _) = chrome {
                    return Int(text.dropLast())
                }
                return nil
            }.sorted()
        }
        let cut = Editing("1. a\n2. b\n3. c\n4. d\n5. e\n")
        defer { cut.close() }
        for leaf in [3, 1] {
            cut.place(leaf, 1)
            cut.press(#selector(NSResponder.insertNewline(_:)))
            cut.press(#selector(NSResponder.insertNewline(_:)))
        }
        cut.type("x")
        cut.place(3, 1)
        cut.press(#selector(NSResponder.insertNewline(_:)))
        cut.type("y")
        #expect(cut.markdown == "1. a\n2. b\n\nx\n\n3. c\n4. y\n5. d\n\n\n\n6. e\n")
        #expect(markers(cut) == Array(1...6))

        let joined = Editing("1. a\n\nfoo\n\n1. c\n2. d\n")
        defer { joined.close() }
        joined.place(2, 1)
        joined.press(#selector(NSResponder.insertNewline(_:)))
        joined.press(#selector(NSResponder.insertNewline(_:)))
        joined.place(1, 0)
        joined.focused?.setSelectedRange(NSRange(location: 0, length: 3))
        joined.press(#selector(NSResponder.deleteBackward(_:)))
        joined.place(0, 1)
        joined.press(#selector(NSResponder.insertNewline(_:)))
        joined.type("b")
        #expect(joined.markdown == "1. a\n2. b\n\n\n\n3. c\n\n\n\n4. d\n")
        #expect(markers(joined) == Array(1...4))

        // Past two of them, the edit stops at the second: cut, given an item, and joined again.
        let twice = Editing("1. a\n2. b\n3. c\n4. d\n")
        defer { twice.close() }
        twice.place(1, 1)
        for _ in 0..<3 {
            twice.press(#selector(NSResponder.insertNewline(_:)))
        }
        twice.place(2, 0)
        twice.type("x")
        twice.place(4, 1)
        twice.press(#selector(NSResponder.insertNewline(_:)))
        twice.type("y")
        twice.place(2, 1)
        twice.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(twice.markdown == "1. a\n2. b\n\n\n\n\n\n3. c\n4. y\n5. d\n")
        #expect(markers(twice) == Array(1...5))
    }

    /// A save renumbering a list writes new numbers on every item after an edit, which nothing shows: the next key
    /// shows none of those items afresh, and each still shows the number it has in its list.
    @Test
    func theKeyAfterASaveThatRenumberedAListShowsNoItemAfresh() {
        let editing = Editing((1...8).map { "\($0). item \($0)" }.joined(separator: "\n") + "\n")
        defer { editing.close() }
        var session = editing.document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(0, 6)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("x")
        session = MarkdownSerializer.serialize(session).document
        #expect(session.leaves[2].containers.frames.first?.listItem?.marker == .ordered(start: 1, number: 3, delimiter: UInt8(ascii: ".")))
        let mounts = editing.list.statistics.mounts
        editing.type("y")
        #expect(editing.list.statistics.mounts == mounts)
        let markers = editing.list.canvas.chrome.compactMap { chrome -> String? in
            if case .marker(let text, _, _) = chrome {
                return text
            }
            return nil
        }
        #expect(markers.compactMap { Int($0.dropLast()) }.sorted() == Array(1...9))
    }

    /// `# ` at a paragraph's start makes it a heading, as one undo step after the typing's, which brings back `# `.
    @Test
    func typedMarkdownTurnsTheParagraphIntoItsBlock() {
        let editing = Editing("Intro\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("#")
        editing.type(" ")
        #expect(editing.document.leaves[1].kind == .heading(level: 1, style: .atx(closed: false)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.type("Title")
        #expect(editing.markdown == "Intro\n\n# Title\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.document.leaves[1].kind == .paragraph)
        #expect(editing.text(1) == "# ")
    }

    /// Typed at the start of a paragraph opening with bold, where the marker takes the bold, a block's Markdown still
    /// makes its block, the bold kept as written.
    @Test(arguments: [("# ", "# **Note:** more\n"), ("- ", "- **Note:** more\n"), ("> ", "> **Note:** more\n")])
    func blockMarkdownTypedBeforeBoldMakesItsBlock(typed: String, expected: String) {
        let editing = Editing("**Note:** more\n")
        defer { editing.close() }
        editing.place(0, 0)
        for character in typed {
            editing.type(String(character))
        }
        #expect(editing.markdown == expected)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
    }

    @Test(arguments: [("- ", "- item\n"), ("1. ", "1. item\n"), ("123456789. ", "123456789. item\n"), ("> ", "> item\n"), ("[ ] ", "- [ ] item\n")])
    func listAndQuoteMarkdownMakesTheirBlocks(typed: String, expected: String) {
        let editing = Editing("x\n")
        defer { editing.close() }
        editing.place(0, 0)
        for character in typed {
            editing.type(String(character))
        }
        editing.type("item")
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == expected)
    }

    @Test
    func clickingATaskBoxChecksIt() throws {
        let editing = Editing("- [ ] a\n- [x] b\n")
        defer { editing.close() }
        let box = try #require(editing.checkbox(0))
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: box.midX, y: box.midY), to: nil))
        #expect(editing.markdown == "- [x] a\n- [x] b\n")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "- [ ] a\n- [x] b\n")
    }

    /// A box stays as it's set whatever else its line holds: unchecked, with `[x]` in code or typed after it, it saves
    /// unchecked, with nothing for the save to read again.
    @Test
    func aTaskBoxStaysAsSetWhateverItsLineHolds() throws {
        let editing = Editing("- [x] see `[x]`\n")
        defer { editing.close() }
        let box = try #require(editing.checkbox(0))
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: box.midX, y: box.midY), to: nil))
        editing.place(0, Int.max)
        editing.type(" [X]")
        let saved = MarkdownSerializer.serialize(editing.document)
        #expect(String(utf8: saved.bytes) == "- [ ] see `[x]` [X]\n")
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves[0].containers.listItem?.task == false)
    }

    /// A setext heading starting with a box, Backspaced into an empty item above, stays a heading with that text: the
    /// item doesn't become a task.
    @Test(arguments: zip(["[x] Title", "[ ] Title"], ["[x\\] Title", "\\[ ] Title"]))
    func aSetextHeadingsBoxStaysTextInAnItem(_ title: String, _ written: String) {
        let editing = Editing("-\n\n\(title)\n===\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        let saved = MarkdownSerializer.serialize(editing.document)
        #expect(String(utf8: saved.bytes).hasPrefix("- \(written)\n  ==="))
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.map(\.kind) == [.heading(level: 1, style: .setext)])
        #expect(saved.document.leaves[0].containers.listItem?.task == nil)
    }

    /// An ordered list shows its numbers as Markdown renders them, counting on from its start whatever's written.
    @Test
    func orderedItemsShowTheirNumbers() {
        let editing = Editing("3. a\n1. b\n9. c\n")
        defer { editing.close() }
        let markers = editing.list.canvas.chrome.compactMap { chrome -> String? in
            if case .marker(let text, _, _) = chrome {
                return text
            }
            return nil
        }
        #expect(Set(markers) == ["3.", "4.", "5."])
        // A new item counts on the numbers after it.
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let renumbered = editing.list.canvas.chrome.compactMap { chrome -> String? in
            if case .marker(let text, _, _) = chrome {
                return text
            }
            return nil
        }
        #expect(Set(renumbered) == ["3.", "4.", "5.", "6."])
    }

    @Test
    func optionCommandArrowsMoveTheBlock() {
        let editing = Editing("- a\n- b\n- c\n")
        defer { editing.close() }
        editing.place(2, 1)
        editing.list.engine.moveBlock(down: false)
        #expect(editing.markdown == "- a\n- c\n- b\n")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 1))
        editing.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "- c\n- a\n- b\n")
        #expect(editing.list.engine.blockSelection?.range == 1..<2)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "- a\n- c\n- b\n")
    }

    @Test
    func draggingAHandleMovesTheBlock() throws {
        let editing = Editing("First.\n\nSecond.\n\nThird.\n")
        defer { editing.close() }
        let handle = try editing.handle(0)
        let below = try editing.point(2, 6)
        try editing.drag(from: handle, through: [NSPoint(x: handle.x, y: below.y - 4), NSPoint(x: handle.x, y: below.y - 12)])
        #expect(editing.markdown == "Second.\n\nThird.\n\nFirst.\n")
        #expect(editing.list.engine.blockSelection?.range == 2..<3)
    }

    /// Dragged right, past an item's edge, a block goes into it.
    @Test
    func draggingAHandleRightNestsTheBlock() throws {
        let editing = Editing("- a\n\nPara\n")
        defer { editing.close() }
        let handle = try editing.handle(1)
        let indent = editing.list.theme.pointsPerEm * EditorMetrics.listIndent
        try editing.drag(from: handle, through: [NSPoint(x: handle.x + indent, y: handle.y + 1), NSPoint(x: handle.x + indent, y: handle.y + 2)])
        #expect(editing.markdown == "- a\n\n  Para\n")
    }

    /// A reload while the handle is held (the file changed on disk) ends the drag with nothing moved: the block it took
    /// was the old document's.
    @Test
    func aReloadDuringAHandleDragMovesNothing() throws {
        let editing = Editing("A.\n\nB.\n\nC.\n\nD.\n")
        defer { editing.close() }
        let handle = try editing.handle(3)
        let top = try editing.point(0, 0)
        let mouse = { (type: NSEvent.EventType, point: NSPoint) throws -> NSEvent in
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: editing.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        let events = try [mouse(.leftMouseDragged, NSPoint(x: handle.x, y: top.y)), mouse(.leftMouseDragged, NSPoint(x: handle.x, y: top.y + 2)),
                          mouse(.leftMouseUp, NSPoint(x: handle.x, y: top.y + 2))]
        editing.list.dragEvents = { follow in
            _ = follow(events[0])
            editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Only.\n")))
            for event in events.dropFirst() where !follow(event) {
                return
            }
        }
        defer { editing.list.dragEvents = nil }
        editing.list.canvas.mouseDown(with: try mouse(.leftMouseDown, handle))
        #expect(editing.markdown == "Only.\n")
        #expect(editing.list.engine.draggedUnit == nil)
    }

    /// Format ▸ Indent lands an input method's composition before moving the item, rather than dropping it with the view.
    @Test
    func indentingKeepsAComposition() throws {
        let editing = Editing("- a\n- b\n")
        defer { editing.close() }
        editing.place(1, 1)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.indentListItem(nil)
        #expect(editing.markdown == "- a\n  - bか\n")
    }

    @Test
    func clickingAHandleSelectsTheBlock() throws {
        let editing = Editing("- a\n  - b\n- c\n")
        defer { editing.close() }
        let handle = try editing.handle(0)
        try editing.drag(from: handle, through: [handle])
        #expect(editing.list.engine.blockSelection?.range == 0..<2)
        #expect(editing.markdown == "- a\n  - b\n- c\n")
    }

    /// Esc then Delete on an item's first block lifts its nested items into its place, as deleting the same text does,
    /// rather than leaving them under a marker with nothing on its line.
    @Test
    func deletingAnItemsFirstBlockWholeLiftsItsNestedItems() {
        let editing = Editing("- a\n  - b\n    - [ ] c\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.focused?.cancelOperation(nil)
        #expect(editing.list.engine.blockSelection?.range == 1..<2)
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "- a\n  - [ ] c\n")
        editing.list.undo()
        #expect(editing.markdown == "- a\n  - b\n    - [ ] c\n")
    }
}

extension EditorWindowTests.Editing {
    var markdown: String {
        String(utf8: MarkdownSerializer.serialize(document).bytes)
    }

    /// The task box beside leaf `leaf`, in the canvas.
    func checkbox(_ leaf: Int) -> NSRect? {
        list.canvas.chrome.lazy.compactMap { chrome -> NSRect? in
            if case let .checkbox(rect, _, boxLeaf, _) = chrome, boxLeaf == leaf {
                return rect
            }
            return nil
        }.first
    }

    /// The middle of the handle of leaf `leaf`'s block, shown as the pointer comes over it, in the window.
    func handle(_ leaf: Int) throws -> NSPoint {
        let view = try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: leaf)]?.view.textBlock)
        list.engine.updateHandle(at: NSPoint(x: view.frameInList.midX, y: view.frameInList.midY))
        let rect = try #require(list.canvas.handle?.rect)
        return list.canvas.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
    }

    /// A click at `point` in the window: a press and a release there.
    func click(at point: NSPoint) throws {
        try drag(from: point, through: [point])
    }
}
