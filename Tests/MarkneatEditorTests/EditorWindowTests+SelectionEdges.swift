import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A selection across blocks at its edges: where it starts against a block it shows nothing of, a drag from below a
/// divider or a table, blocks given back, ⌘↑ and ⌘↓ with and without Shift, and a paste over selected blocks.
extension EditorWindowTests {
    /// Each keeps what the key before it selected.
    @Test
    func commandShiftArrowsGrowASelectionPastItsAnchor() throws {
        let editing = Editing("Alpha one.\n\nBravo two.\n\nCharlie three.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(1, 5)
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        let upward = try #require(engine.selection)
        #expect(upward.anchor == DocumentPosition(index: 1, offset: 5))
        #expect(upward.focus.index == 0)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        #expect(engine.selection == DocumentSelection(anchor: upward.focus, focus: DocumentPosition(index: 2, offset: 14)))
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)))
        #expect(engine.selection == DocumentSelection(anchor: DocumentPosition(index: 2, offset: 14), focus: DocumentPosition(index: 0, offset: 0)))
    }

    /// The block's text view takes the grown selection back.
    @Test
    func commandShiftDownGrowsASelectionWithinABlockPastItsAnchor() throws {
        let editing = Editing("```\nalpha\nbravo\ncharlie\n```\n")
        defer { editing.close() }
        editing.place(0, 8)
        editing.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        let view = try #require(editing.focused)
        let upward = view.selectedRange()
        try #require(upward.length > 0 && NSMaxRange(upward) == 8)
        editing.press(#selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
        let end = (view.string as NSString).length
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused === view)
        #expect(view.selectedRange() == NSRange(location: upward.location, length: end - upward.location))
        #expect(view.anchorLocation == upward.location)
    }

    /// ⌘↓ or ⌘↑ with a selection across blocks leaves it, the caret going to the document's edge, as from a caret in a
    /// block, rather than only scrolling with the selection kept for the next key.
    @Test(arguments: [false, true])
    func commandArrowsLeaveASelectionAcrossBlocks(toEnd: Bool) {
        let editing = Editing("First words.\n\nSecond words.\n\nThird words.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 3), focus: DocumentPosition(index: 1, offset: 4))
        #expect(editing.list.engine.selection != nil)
        let selector = toEnd ? #selector(NSResponder.moveToEndOfDocument(_:)) : #selector(NSResponder.moveToBeginningOfDocument(_:))
        editing.list.canvas.doCommand(by: selector)
        #expect(editing.list.engine.selection == nil)
        #expect(editing.caret == (toEnd ? DocumentPosition(index: 2, offset: 12) : DocumentPosition(index: 0, offset: 0)))

        // Blocks selected (Esc) go too, rather than stay selected off screen for the next key to delete.
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 1))
        editing.list.canvas.doCommand(by: selector)
        #expect(editing.list.engine.blockSelection == nil)
        #expect(editing.caret == (toEnd ? DocumentPosition(index: 2, offset: 12) : DocumentPosition(index: 0, offset: 0)))
    }

    /// A selection starting at a block's very end (⇧↓ from a line's end) shows nothing of that block selected, and Esc
    /// selects only the blocks after it; only the break between two blocks selects the first.
    @Test(arguments: [(3, 1..<2), (0, 0..<1)])
    func escOnASelectionFromABlocksEndSelectsTheBlocksAfter(endOffset: Int, selected: Range<Int>) {
        let editing = Editing("First.\n\nSecond.\n\nThird.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 1, offset: endOffset))
        editing.list.canvas.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(editing.list.engine.blockSelection?.range == selected)
    }

    /// A selection starting before the end of all a block shows, past its model's end, takes the block in for Esc, as
    /// its last characters show selected.
    @Test
    func aSelectionFromPastTheModelsEndTakesInWhatItShows() {
        let editing = Self.droppedSpace("Intro.\n\nabc\ndef ghi\n\nNext.\n", leaf: 1)
        defer { editing.close() }
        #expect(Self.view(editing, leaf: 1)?.string == "abc  def ghi")
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 11), focus: DocumentPosition(index: 2, offset: 3))
        editing.list.canvas.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(editing.list.engine.blockSelection?.range == 1..<3)
    }

    /// ⌥⌘↓ with a selection starting at a block's very end moves only the blocks it shows selected, and the selection
    /// goes along from the moved block's start.
    @Test
    func movingASelectionFromABlocksEndLeavesThatBlock() {
        let editing = Editing("First.\n\nSecond.\n\nThird.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 1, offset: 3))
        editing.list.engine.moveBlock(down: true)
        #expect(editing.markdown == "First.\n\nThird.\n\nSecond.\n")
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 3))
    }

    /// A drag from the gap below a divider into the paragraph under it selects the paragraph's text alone, as a click
    /// there puts the caret in the paragraph: the divider isn't taken in, for Backspace to delete. One up from there, or
    /// from above ending there, takes the divider, so Delete leaves the paragraphs on either side apart.
    @Test(arguments: [false, true])
    func aDragFromBelowADividerSelectsOnlyTheTextUnderIt(upward: Bool) throws {
        let editing = Editing("Intro.\n\n---\n\nAfter words.\n")
        defer { editing.close() }
        let below = try Self.belowTheDivider(in: editing)
        try editing.drag(from: below, through: [try editing.point(2, 5)])
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 5))

        if upward {
            try editing.drag(from: below, through: [try editing.point(0, 3)])
        } else {
            try editing.drag(from: try editing.point(0, 3), through: [below])
        }
        #expect(editing.list.engine.selection?.end == DocumentPosition(index: 1, offset: 0))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "Int\n\nAfter words.\n")
    }

    /// A shift-drag up from the gap below a divider with nothing to extend from (the divider selected as a block, the
    /// canvas holding the keyboard) is a plain press's: it goes from the divider, so Delete keeps the paragraphs apart.
    @Test
    func aShiftDragUpFromBelowADividerWithNothingToExtendGoesFromIt() throws {
        let editing = Editing("Intro.\n\n---\n\nAfter words.\n")
        defer { editing.close() }
        editing.list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 1))
        let below = try Self.belowTheDivider(in: editing)
        let into = try editing.point(0, 3)
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: .shift, timestamp: 0, windowNumber: editing.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
        }
        let events = [try mouse(.leftMouseDragged, at: into), try mouse(.leftMouseUp, at: into)]
        editing.list.dragEvents = { follow in
            for event in events {
                guard follow(event) else {
                    return
                }
            }
        }
        defer { editing.list.dragEvents = nil }
        editing.list.trackSelection(from: try mouse(.leftMouseDown, at: below), extending: true)
        #expect(editing.list.engine.selection?.end == DocumentPosition(index: 1, offset: 0))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "Int\n\nAfter words.\n")
    }

    /// In the window, a point in the gap between `editing`'s divider (leaf 1) and the paragraph after it.
    private static func belowTheDivider(in editing: Editing) throws -> NSPoint {
        try gap(aboveLeaf: 2, in: editing)
    }

    /// In the window, a point in the gap above leaf `leaf`.
    private static func gap(aboveLeaf leaf: Int, in editing: Editing) throws -> NSPoint {
        let item = editing.list.engine.index.firstItem(ofLeaf: leaf)
        try #require(editing.list.engine.index.gap(ofItem: item) > 2)
        let top = editing.list.engine.columnGeometry().top + editing.list.engine.index.y(ofItem: item) + 1
        return editing.list.canvas.convert(NSPoint(x: editing.list.engine.columnGeometry().leading + 4, y: top), to: nil)
    }

    /// The drag takes the header whole, as one from below any other table takes its last row.
    @Test(arguments: [false, true])
    func typingOverADragToOrFromBelowAHeaderOnlyTableKeepsWhatsTyped(upward: Bool) throws {
        let editing = Editing("Intro.\n\n| a |\n| - |\n\n---\n\nAfter words.\n")
        defer { editing.close() }
        let below = try Self.gap(aboveLeaf: 3, in: editing)
        #expect(editing.list.engine.position(at: editing.list.canvas.convert(below, from: nil))?.index == 2)
        let words = try editing.point(4, 5)
        try editing.drag(from: upward ? words : below, through: [upward ? below : words])
        #expect(editing.list.engine.selection?.start == DocumentPosition(index: 1, offset: 0))
        #expect(editing.list.engine.selection?.end == DocumentPosition(index: 4, offset: 5))
        editing.list.typeOverSelection("x", event: nil)
        #expect(editing.markdown == "Intro.\n\nx words.\n")
    }

    @Test
    func aClickBetweenAHeaderOnlyTableAndADividerGoesToTheHeadersEnd() throws {
        let editing = Editing("Intro.\n\n| a |\n| - |\n\n---\n\nAfter words.\n")
        defer { editing.close() }
        try editing.click(at: try Self.gap(aboveLeaf: 3, in: editing))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 1))
    }

    /// As UIKit draws a selection whose handle was dragged below a table, or to a row's start.
    @Test(arguments: [("| a |\n| - |\n", 2, 1), ("| a |\n| - |\n| b |\n", 3, 3)])
    func aRangeWithAnEndAtATableHighlightsTheRowItTakes(table: String, last: Int, taken: Int) {
        let editing = Editing("Intro.\n\n\(table)\n---\n\nAfter words.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        let start = DocumentPosition(index: last, offset: engine.length(ofLeaf: last))
        let end = DocumentPosition(index: last + 2, offset: 5)
        let rects = engine.highlightRects(from: start, to: end)
        let geometry = engine.columnGeometry()
        #expect(rects.first?.origin == CGPoint(x: geometry.leading, y: engine.blockTop(ofLeaf: taken, geometry)))
        engine.select(anchor: end, focus: start)
        #expect(engine.selection?.start == DocumentPosition(index: taken, offset: 0))

        let into = engine.highlightRects(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: taken, offset: 0))
        #expect(into.last?.maxY == engine.blockBottom(ofLeaf: taken, geometry))
    }

    /// ⇧Page Up, or a selection handle on iPhone, can leave either end there.
    @Test
    func onlyASelectionsStartMovesOffADelimiterRow() {
        let editing = Editing("Intro.\n\n| a |\n| - |\n\nAfter words.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        let delimiter = DocumentPosition(index: 2, offset: 0)
        engine.select(anchor: DocumentPosition(index: 3, offset: 5), focus: delimiter)
        #expect(engine.selection?.focus == DocumentPosition(index: 1, offset: 0))
        engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: delimiter)
        #expect(engine.selection?.focus == delimiter)
    }

    /// A paste over a selection from a divider to the end of a table with no body rows, the document's last, lands in
    /// a paragraph where the selection started.
    @Test
    func pastingOverASelectionToAHeaderOnlyTableAtTheEndLandsInAParagraph() {
        let editing = Editing("Intro\n\n---\n\n| a |\n| - |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("x", forType: .string)
        let end = DocumentPosition(index: 2, offset: editing.list.engine.length(ofLeaf: 2))
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: end)
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == "Intro\n\nx\n")
    }

    /// Paste over selected blocks that take a list item's first block but not the rest of it: the rest follows the
    /// pasted block, as after a join, rather than staying under a marker with nothing of its own (both items selected)
    /// or going to the item before (one item after another); where no item takes it, it lifts out, as after a join.
    @Test(arguments: [
        ("- a\n- b\n  - c\n", 0...1, "- x\n  - c\n"),
        ("- a\n- b\n  - c\n", 1...1, "- a\n- x\n  - c\n"),
        ("- a\n- b\n- c\n  - d\n", 1...2, "- a\n- x\n  - d\n"),
        // A loose list (its item holds a blank line): the new item is written loose.
        ("- p\n- a\n\n  more\n", 1...1, "- p\n\n- x\n\n  more\n"),
        ("Intro\n\n- a\n  - c\n", 0...1, "x\n\n- c\n"),
        // A paragraph left in the second item joins the pasted one's, as after a join.
        ("- a\n- b\n\n  more\n", 0...1, "- x\n\n  more\n")
    ])
    func pastingOverAnItemsFirstBlockKeepsItsRestAfterThePaste(_ markdown: String, blocks: ClosedRange<Int>, _ pasted: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("x", forType: .string)
        editing.list.engine.selectBlocks(BlockSelection(anchor: blocks.lowerBound, focus: blocks.upperBound))
        editing.list.engine.paste(asPlainText: false)
        #expect(editing.markdown == pasted)
    }

    /// What's nested under the last bullet taken goes to the one the new text is in.
    @Test
    func typingOrPastingOverWholeItemsKeepsWhatsNested() {
        let source = "- foo\n- bar\n  - c\n- d\n"
        for (paste, expected) in [
            (nil, "- x\n  - c\n- d\n"),
            ("text", "- text\n  - c\n- d\n"),
            ("- x\n- y", "- x\n- y\n  - c\n- d\n")
        ] {
            let editing = Editing(source)
            defer { editing.close() }
            editing.list.engine.select(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 3), backward: false)
            if let paste {
                editing.list.engine.pasteFragment(DocumentFragment(markdown: paste), named: "Paste")
            } else {
                editing.list.typeOverSelection("x", event: nil)
            }
            #expect(editing.markdown == expected)
            editing.controller.undoManager.undo()
            #expect(editing.markdown == source)
        }
    }

    /// ⇧Return's break goes into the item left, as text does; Return's new line goes in elsewhere.
    @Test(arguments: [
        (true, "- \\\n  x\n  - c\n- d\n"), (false, "x\n\n- - c\n- d\n")
    ])
    func returnOverWholeItemsThenText(shift: Bool, expected: String) {
        let editing = Editing("- foo\n- bar\n  - c\n- d\n")
        defer { editing.close() }
        editing.list.engine.select(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 3), backward: false)
        editing.sendReturn(shift ? .shift : [])
        editing.type("x")
        #expect(editing.markdown == expected)
    }

    /// A definition takes no line break: typed into it, the text would take the definition with it.
    @Test
    func shiftReturnOverADefinitionKeepsTheNextOne() {
        let editing = Editing("Intro\n\n[a]: http://x.y\n\n[b]: http://z.w\n\nSee [a] and [b]\n")
        defer { editing.close() }
        editing.list.engine.select(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 0), backward: false)
        editing.sendReturn(.shift)
        editing.press(#selector(NSResponder.moveUp(_:)))
        editing.type("zz")
        #expect(editing.markdown == "Intro\n\nzz\n\n[b]: http://z.w\n\nSee [a] and [b]\n")
    }

    /// Over a divider, which text can't replace by itself.
    @Test
    func severalLinesPutOverASelectionStayTogether() {
        let editing = Editing("- foo\n- ***\n- bar\n  - c\n- d\n")
        defer { editing.close() }
        editing.list.engine.select(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 2, offset: 3), backward: false)
        #expect(editing.list.insertOverSelection("zz\nyy"))
        #expect(editing.markdown.hasPrefix("- zz\n- yy\n"))
    }

    @Test(arguments: [false, true])
    func severalLinesPutOverANestedEmptyBulletTakeItsPlace(asBlocks: Bool) {
        let editing = Editing("- a\n  - b\n  -\n  - d\n- e\n")
        defer { editing.close() }
        if asBlocks {
            editing.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 2))
        } else {
            editing.list.engine.select(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 2, offset: 0), backward: false)
        }
        #expect(editing.list.insertOverSelection("zz\nyy"))
        #expect(editing.markdown == "- zz\n  - d\n- yy\n- e\n")
    }

    /// From the paragraph above the blocks or the one below them, to the other and back.
    @Test(
        arguments: [
            "| a |\n| - |\n", "| a |\n| - |\n| b |\n", "| a |\n| - |\n| b |\n| c |\n", "<div>x</div>\n\n| a |\n| - |\n",
            "| a |\n| - |\n\n<div>x</div>\n"
        ],
        [(false, false), (false, true), (true, false), (true, true)]
    )
    func shiftArrowsGiveBackEachBlockTheyTookWhole(blocks: String, move: (upward: Bool, sideways: Bool)) {
        let (upward, sideways) = move
        let editing = Editing("Intro words.\n\n\(blocks)\nAfter words.\n")
        defer { editing.close() }
        let last = editing.list.engine.index.leafCount - 1
        if sideways {
            editing.place(upward ? last : 0, upward ? 0 : 12)
        } else {
            editing.place(upward ? last : 0, 3)
        }
        let next = sideways ? #selector(NSResponder.moveRightAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:))
        let previous = sideways ? #selector(NSResponder.moveLeftAndModifySelection(_:)) : #selector(NSResponder.moveUpAndModifySelection(_:))
        var taken = [editing.ends]
        // The delimiter row isn't a step.
        for _ in 1..<last {
            editing.extend(upward ? previous : next)
            taken.append(editing.ends)
        }
        #expect(Set(taken.map(\.?.focus)).count == last)
        #expect(taken.last??.focus.index == (upward ? 0 : last))
        for before in taken.dropLast().reversed() {
            editing.extend(upward ? next : previous)
            #expect(editing.ends == before)
        }
    }

    @Test
    func commandShiftLeftFromPastRenderedHTMLGoesToItsStart() {
        let editing = Editing("Intro words.\n\n<div>x</div>\n\nAfter words.\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.extend(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(editing.ends?.focus.offset != 0)
        editing.extend(#selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)))
        #expect(editing.ends?.focus == DocumentPosition(index: 1, offset: 0))
    }

    @Test(arguments: [false, true])
    func shiftArrowsBackToTheRowTheyStartedInKeepItSelected(upward: Bool) {
        let editing = Editing("Intro words.\n\n| apple |\n| - |\n| berry |\n\nAfter words.\n")
        defer { editing.close() }
        let previous = #selector(NSResponder.moveUpAndModifySelection(_:)), next = #selector(NSResponder.moveDownAndModifySelection(_:))
        // The first press only reaches the row's edge.
        for steps in [1, 2] {
            editing.place(upward ? 3 : 1, 2)
            for _ in 0...steps {
                editing.extend(upward ? previous : next)
            }
            for _ in 0..<steps {
                editing.extend(upward ? next : previous)
            }
            #expect(editing.list.engine.selection == nil)
            #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 5))
            #expect(editing.list.engine.selectionIsBackward() == upward)
        }
    }

    /// AppKit's own Shift-moves would pull at the anchor, already at the row's edge.
    @Test(arguments: [(false, false, 0..<11), (false, true, 0..<14), (true, false, 4..<15), (true, true, 1..<15)])
    func shiftArrowsGoOnThroughTheRowTheyCameBackTo(upward: Bool, sideways: Bool, left: Range<Int>) {
        let editing = Editing("Intro words.\n\n| one<br>two | one<br>two |\n| - | - |\n\nAfter words.\n")
        defer { editing.close() }
        let next = sideways ? #selector(NSResponder.moveRightAndModifySelection(_:)) : #selector(NSResponder.moveDownAndModifySelection(_:))
        let previous = sideways ? #selector(NSResponder.moveLeftAndModifySelection(_:)) : #selector(NSResponder.moveUpAndModifySelection(_:))
        editing.place(1, upward ? 0 : 15)
        editing.extend(upward ? previous : next)
        #expect(editing.list.engine.selection != nil)
        editing.extend(upward ? next : previous)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 15))
        editing.extend(upward ? next : previous)
        #expect(editing.focused?.selectedRange() == NSRange(left))
    }

    /// Where the list moves the selection itself, not the row's view.
    @Test
    func shiftUpInAReadOnlyRowStaysInItsCell() {
        let editing = Editing("| one<br>two | one<br>two |\n| - | - |\n")
        defer { editing.close() }
        editing.list.isEditable = false
        let caret = DocumentPosition(index: 0, offset: 5)
        editing.list.engine.select(anchor: caret, focus: caret)
        editing.list.canvas.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(editing.list.engine.selection == DocumentSelection(anchor: caret, focus: DocumentPosition(index: 0, offset: 1)))
    }

    @Test(arguments: [false, true])
    func aShiftMoveInARowTallerThanTheWindowKeepsItsPlace(readOnly: Bool) {
        let cell = (0..<60).map(String.init).joined(separator: "<br>")
        let editing = Editing("| a |\n| - |\n| \(cell) |\n", height: 200)
        defer { editing.close() }
        let engine = editing.list.engine
        editing.list.isEditable = !readOnly
        let end = DocumentPosition(index: 2, offset: engine.length(ofLeaf: 2))
        engine.select(anchor: DocumentPosition(index: 2, offset: 0), focus: end)
        engine.revealLine(at: end, isEnd: true, wholeRow: false)
        let top = engine.visibleTop
        #expect(top > 200)
        editing.extend(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.ends?.focus == DocumentPosition(index: 2, offset: end.offset - 1))
        #expect(engine.visibleTop == top)
    }

    /// The blocks above it measured only as they come into view, taller than their estimates.
    @Test
    func aLineFarOffScreenIsRevealed() {
        let body = Array(repeating: String(repeating: "京都の紅葉を見に行く", count: 20), count: 120).joined(separator: "\n\n")
        let editing = Editing(body + "\n", height: 600)
        defer { editing.close() }
        let engine = editing.list.engine
        let caret = DocumentPosition(index: 60, offset: 1)
        engine.restoreCaret(at: caret)
        engine.revealLine(at: caret, isEnd: false, wholeRow: false)
        let line = engine.caretLine(at: caret, isEnd: false, engine.columnGeometry())
        #expect(line.top >= engine.visibleTop && line.bottom <= engine.visibleBottom)
    }

    @Test
    func aShiftMoveFromACellTabbedToKeepsItsStart() {
        let editing = Editing("| one | two |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 0)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 4, length: 3))
        editing.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editing.focused?.selectedRange() == NSRange(location: 4, length: 2))
    }
}

private extension EditorWindowTests.Editing {
    /// The selection's ends, the list's own or the focused block's, a caret's too.
    var ends: DocumentSelection? {
        list.engine.selection ?? list.engine.keyboardBlockSelection() ?? caret.map { DocumentSelection(anchor: $0, focus: $0) }
    }

    /// Presses `selector` where the keyboard is: in a block, or on the canvas once the list holds the selection.
    func extend(_ selector: Selector) {
        if let focused {
            focused.doCommand(by: selector)
        } else {
            list.canvas.doCommand(by: selector)
        }
    }
}
