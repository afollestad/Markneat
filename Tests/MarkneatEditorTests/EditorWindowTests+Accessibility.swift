import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The rendered document as VoiceOver reads it: one text area over every block's text, mounted or not, with the caret
/// and selection in its offsets, lines, places on screen, a Headings rotor, and actions at the caret.
extension EditorWindowTests {
    static let accessibleMarkdown = "# Trip\n\nWe leave **Friday**.\n\n- [ ] Pack\n- Rain jacket\n\n```\nlet a = 1\n```\n\n"
        + "| Day | Stop |\n| --- | --- |\n| Fri | Coast |\n"

    /// The canvas is the text area, its value the model's text; the block views aren't elements of their own.
    @Test
    func theDocumentReadsAsOneTextArea() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        #expect(canvas.isAccessibilityElement() && canvas.accessibilityRole() == .textArea)
        #expect(canvas.accessibilityValue() as? String == text.string(in: 0..<text.length))
        #expect(canvas.accessibilityNumberOfCharacters() == text.length)
        #expect(canvas.accessibilityString(for: NSRange(location: 0, length: 13)) == "Trip\nWe leave")
        #expect(editing.list.engine.mounted.values.allSatisfy { !$0.view.textBlock.isAccessibilityElement() })
        #expect(canvas.accessibilityChildren()?.isEmpty == true)
        // The text area is what has focus while a block has the keyboard.
        editing.place(1, 3)
        #expect(canvas.isAccessibilityFocused())
    }

    /// The caret and selection read in the text's offsets, and VoiceOver can set them, within a block or across blocks.
    @Test
    func theSelectionReadsAndSetsInDocumentOffsets() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        editing.place(1, 3)
        #expect(canvas.accessibilitySelectedTextRange() == NSRange(location: text.start(ofLeaf: 1) + 3, length: 0))
        #expect(canvas.accessibilityInsertionPointLineNumber() == 1)
        canvas.setAccessibilitySelectedTextRange(NSRange(location: text.start(ofLeaf: 2) + 1, length: 0))
        #expect(editing.caret == DocumentPosition(index: 2, offset: 1))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: text.start(ofLeaf: 1) + 2 - 2))
        let selection = DocumentSelection(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 2))
        #expect(editing.list.engine.selection == selection)
        #expect(canvas.accessibilitySelectedText() == "ip\nWe")
        #expect(canvas.isAccessibilityFocused())
    }

    /// A line is a block's text, or a code line; its place on screen is where its block shows it, and a point there
    /// reads back as a character in it.
    @Test
    func linesAndPlacesFollowTheBlocks() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        let line = canvas.accessibilityLine(for: text.start(ofLeaf: 1) + 4)
        #expect(canvas.accessibilityRange(forLine: line) == NSRange(location: text.start(ofLeaf: 1), length: text.text(ofLeaf: 1).utf16.count + 1))
        let paragraph = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        let shown = editing.window.convertToScreen(paragraph.convert(paragraph.bounds, to: nil))
        let word = canvas.accessibilityFrame(for: NSRange(location: text.start(ofLeaf: 1) + 3, length: 5))
        #expect(!word.isEmpty && shown.insetBy(dx: -1, dy: -1).contains(word))
        let range = canvas.accessibilityRange(for: NSPoint(x: word.midX, y: word.midY))
        #expect(range.location >= text.start(ofLeaf: 1) + 3 && NSMaxRange(range) <= text.start(ofLeaf: 1) + 8)
    }

    /// The text area counts in the model's text, which a save can leave short of what a block's view shows (spaces typed
    /// before a line's end or at a paragraph's, which Markdown can't hold): the selection, and places on screen, are
    /// where the view shows them.
    @Test
    func theTextAreaCountsInTheModelsText() throws {
        let editing = Editing("abc\ndef ghi\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.type(" ")
        editing.place(0, 12)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 0)
        let canvas = editing.list.canvas
        let view = try #require(editing.focused)
        let shown = NSRange(location: 9, length: 3)
        let found = NSRange(location: 8, length: 3)
        canvas.setAccessibilitySelectedTextRange(found)
        #expect(view.selectedRange() == shown)
        #expect(canvas.accessibilitySelectedText() == "ghi")
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 8, length: 0))
        #expect(view.selectedRange() == NSRange(location: 9, length: 0))

        let layoutManager = try #require(view.layoutManager)
        let glyphs = layoutManager.glyphRange(forCharacterRange: shown, actualCharacterRange: nil)
        let drawn = layoutManager.boundingRect(forGlyphRange: glyphs, in: try #require(view.textContainer))
        let origin = view.textContainerOrigin
        let word = editing.window.convertToScreen(view.convert(drawn.offsetBy(dx: origin.x, dy: origin.y), to: nil))
        let frame = canvas.accessibilityFrame(for: found)
        #expect(abs(frame.minX - word.minX) < 0.5 && abs(frame.width - word.width) < 0.5)
        #expect(canvas.accessibilityRange(for: NSPoint(x: word.minX + 1, y: word.midY)) == NSRange(location: 8, length: 1))

        // Text an assistive app puts in its place replaces it, splitting the paragraph.
        canvas.setAccessibilitySelectedTextRange(found)
        canvas.setAccessibilitySelectedText("X\nY")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "abc\ndef X\n\nY\n")

        // Whole blocks count in the document's text, and the text replaces them whole.
        let blocks = Editing("abc ghi\n\nnext\n")
        defer { blocks.close() }
        blocks.place(0, 7)
        blocks.type(" ")
        Self.readBackAsSaved(blocks, leaf: 0)
        blocks.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        blocks.list.canvas.setAccessibilitySelectedText("Z")
        #expect(DocumentText(blocks.document).text(ofLeaf: 0) == "Z")
    }

    /// A selection VoiceOver sets across blocks counts its ends in what their blocks show, mounted for it where they
    /// are, and kept mounted while it lasts: what's deleted or replaced after a scroll is what it covered.
    @Test(arguments: [0, 60])
    func aSelectionAcrossBlocksStaysWhereItShows(fillerAbove: Int) throws {
        let filler = { (count: Int) in (0..<count).map { "Filler \($0) of the text." }.joined(separator: "\n\n") }
        let above = fillerAbove > 0 ? filler(fillerAbove) + "\n\n" : ""
        let editing = Editing("Start here.\n\n" + above + "abc\ndef ghi\n\n" + filler(200) + "\n")
        defer { editing.close() }
        let drifted = fillerAbove + 1
        let last = editing.document.leaves.count - 1
        editing.place(drifted, 3)
        editing.type(" ")
        // Away and back, so its view goes and its render, with the space, is kept; then up to the start.
        editing.place(last, 0)
        editing.list.engine.tileBlocks()
        editing.place(drifted + 1, 0)
        editing.list.engine.tileBlocks()
        Self.readBackAsSaved(editing, leaf: drifted)
        editing.place(0, 0)
        editing.list.engine.tileBlocks()
        #expect((editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: drifted)] == nil) == (fillerAbove > 0))

        let text = DocumentText(editing.document)
        let range = NSRange(location: 6, length: text.start(ofLeaf: drifted) + 8 - 6)
        editing.list.canvas.setAccessibilitySelectedTextRange(range)
        #expect(editing.list.engine.selection?.focus == DocumentPosition(index: drifted, offset: 9))
        if fillerAbove > 0 {
            editing.list.canvas.setAccessibilitySelectedText("Z")
        } else {
            editing.list.engine.scroll(toLeaf: last)
            editing.list.engine.tileBlocks()
            editing.list.canvas.setAccessibilitySelectedText("")
        }
        #expect(DocumentText(editing.document).text(ofLeaf: 0) == (fillerAbove > 0 ? "Start Zghi" : "Start ghi"))
    }

    /// A range VoiceOver selects scrolls into view, even in a block kept mounted off screen for a selection that ended
    /// there.
    @Test
    func aRangeVoiceOverSelectsShows() throws {
        let editing = Editing((0..<200).map { "Filler \($0) of the text." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        editing.place(0, 0)
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 2, length: text.start(ofLeaf: 150) + 3 - 2))
        let kept = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 150)]?.view.textBlock)
        #expect(!editing.list.contentView.bounds.intersects(kept.frameInList))
        canvas.setAccessibilitySelectedTextRange(NSRange(location: text.start(ofLeaf: 150) + 1, length: 3))
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 150)]?.view.textBlock)
        #expect(editing.list.contentView.bounds.intersects(view.frameInList))
        #expect(view.selectedRange() == NSRange(location: 1, length: 3))

        // A range in a block partly on screen leaves the view where it is, even when the block's top isn't showing.
        let tall = Editing(Array(repeating: "Words in one long paragraph.", count: 400).joined(separator: " ") + "\n\nAfter.\n")
        defer { tall.close() }
        tall.place(1, 0)
        tall.list.engine.scroll(toLeaf: 0, offset: 2_000)
        tall.list.engine.tileBlocks()
        let shown = tall.list.contentView.bounds
        let middle = tall.window.convertToScreen(tall.list.canvas.convert(NSRect(x: shown.midX, y: shown.midY, width: 1, height: 1), to: nil))
        let inView = tall.list.canvas.accessibilityRange(for: middle.origin)
        tall.list.canvas.setAccessibilitySelectedTextRange(NSRange(location: inView.location, length: 3))
        #expect(tall.list.contentView.bounds.minY == shown.minY)
    }

    /// The rotor steps through every heading, on screen or not, either way, and finds one by its words.
    @Test
    func theHeadingsRotorFindsEveryHeading() throws {
        let markdown = (0..<200).map { $0.isMultiple(of: 50) ? "## Part \($0 / 50)" : "Paragraph \($0) with some words." }
            .joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let list = editing.list
        let rotor = list.headingsRotor
        typealias Direction = NSAccessibilityCustomRotor.SearchDirection
        func step(from item: NSAccessibilityCustomRotor.ItemResult?, _ direction: Direction, filter: String = "") -> String? {
            let parameters = NSAccessibilityCustomRotor.SearchParameters()
            parameters.currentItem = item
            parameters.searchDirection = direction
            parameters.filterString = filter
            return list.rotor(rotor, resultFor: parameters)?.customLabel
        }
        #expect(rotor.type == .heading)
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.searchDirection = .next
        let first = list.rotor(rotor, resultFor: parameters)
        #expect(first?.customLabel == "Part 0")
        #expect(step(from: first, .next) == "Part 1")
        let last = NSAccessibilityCustomRotor.ItemResult(targetElement: list.canvas)
        last.targetRange = NSRange(location: DocumentText(editing.document).length - 1, length: 0)
        #expect(step(from: last, .previous) == "Part 3")
        #expect(step(from: nil, .next, filter: "part 2") == "Part 2")
        #expect(step(from: last, .next) == nil)
    }

    /// VoiceOver's Actions check a task at the caret and run its table's commands.
    @Test
    func actionsCheckTasksAndEditTables() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        editing.place(2, 2)
        let check = try #require(canvas.accessibilityCustomActions()?.first { $0.name == "Check" })
        #expect(check.handler?() == true)
        #expect(editing.markdown.contains("- [x] Pack\n"))
        editing.place(7, 1)
        let names = canvas.accessibilityCustomActions()?.map(\.name) ?? []
        #expect(names.contains("Add Row Below") && !names.contains("Check"))
        try #require(canvas.accessibilityCustomActions()?.first { $0.name == "Add Row Below" }).handler.map { _ = $0() }
        #expect(editing.markdown.hasSuffix("| Fri | Coast |\n|  |  |\n"))
    }

    /// The text says what the screen shows besides it: a list item's marker or task box, and a link.
    @Test
    func theTextNamesMarkersAndLinks() throws {
        let editing = Editing("- [ ] Pack\n- Rain [jacket](https://example.com)\n")
        defer { editing.close() }
        let text = DocumentText(editing.document)
        let attributed = try #require(editing.list.canvas.accessibilityAttributedString(for: NSRange(location: 0, length: text.length)))
        let task = attributed.attribute(.accessibilityListItemPrefix, at: 0, effectiveRange: nil) as? NSAttributedString
        #expect(task?.string == "unchecked")
        let bullet = attributed.attribute(.accessibilityListItemPrefix, at: text.start(ofLeaf: 1), effectiveRange: nil) as? NSAttributedString
        #expect(bullet?.string == "•")
        let link = attributed.attribute(.accessibilityLink, at: text.start(ofLeaf: 1) + 6, effectiveRange: nil) as? NSAccessibilityElement
        #expect(link?.accessibilityRole() == .link && link?.accessibilityLabel() == "jacket")
    }

    /// Text an assistive app inserts goes in as typed: at the caret, joining the run of typing, or over a selection
    /// across blocks as one step, a line feed splitting its block.
    @Test
    func insertedTextGoesInAsTyped() throws {
        let editing = Editing("First part.\n\nSecond part.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        editing.place(0, 5)
        canvas.setAccessibilitySelectedText(" of the")
        #expect(editing.text(0) == "First of the part.")
        // From "part." to the "part." of the second block.
        canvas.setAccessibilitySelectedTextRange(NSRange(location: 13, length: 13))
        canvas.setAccessibilitySelectedText("piece.\nThird ")
        #expect(editing.markdown == "First of the piece.\n\nThird part.\n")
        editing.place(1, 11)
        canvas.setAccessibilitySelectedText("\nNew")
        #expect(editing.markdown == "First of the piece.\n\nThird part.\n\nNew\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "First of the part.\n\nSecond part.\n")
    }

    /// The value reads into a long block, even one starting the document, up to its limit; it stops before a block too
    /// long to read on each edit, though that block's text still reads by range.
    @Test
    func theValueStopsBeforeABlockTooLongToRead() throws {
        let code = (0..<4_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let long = Editing("```\n\(code)\n```\n\nAfter.\n")
        defer { long.close() }
        let whole = DocumentText(long.document)
        #expect(long.document.leaves[0].summary.displayLength >= LeafTextCache.threshold)
        #expect(long.list.canvas.accessibilityValue() as? String == whole.string(in: 0..<whole.length))

        let lines = (0..<15_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let editing = Editing("Intro.\n\n```\n\(lines)\n```\n\nAfter.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        #expect(editing.document.leaves[1].summary.displayLength >= BlockListView.accessibilityValueBlockLimit)
        #expect(canvas.accessibilityValue() as? String == "Intro.\n")
        let text = DocumentText(editing.document)
        let line = try #require(text.range(ofLine: 3))
        #expect(canvas.accessibilityString(for: NSRange(line)) == "let value2 = 2\n")
    }

    /// A long block's style ranges come in pieces that tile its text and the break after it, none splitting a character
    /// in two units, each read as its text; a short block's is its text and break.
    @Test
    func aLongBlocksStyleRangesComeInPieces() throws {
        let emoji = String(repeating: "😀", count: 20_000)
        let editing = Editing("Intro.\n\na\(emoji)\n\nAfter.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        let text = DocumentText(editing.document)
        #expect(canvas.accessibilityStyleRange(for: 2) == NSRange(location: 0, length: 7))
        let start = text.start(ofLeaf: 1)
        let end = text.start(ofLeaf: 2)
        var location = start
        while location < end {
            let range = canvas.accessibilityStyleRange(for: location)
            #expect(range.location == location && range.length > 0 && range.length <= BlockListView.accessibilityStyleRangeLimit + 1)
            #expect(canvas.accessibilityStyleRange(for: NSMaxRange(range) - 1) == range)
            let string = try #require(canvas.accessibilityString(for: range))
            #expect(!string.unicodeScalars.contains { $0.value == 0xFFFD })
            #expect(canvas.accessibilityAttributedString(for: range)?.string == string)
            location = NSMaxRange(range)
        }
        #expect(location == end)
    }

    /// A long block shown in segments is visible from its first segment on screen to its last, not whole, and holds the
    /// text at the screen's middle.
    @Test
    func aLongBlocksVisibleTextIsItsSegmentsOnScreen() throws {
        let lines = (0..<(BlockRenderer.segmentLines * 3)).map { "let line\($0) = compute(\($0)) // a comment" }
        let editing = Editing("Intro.\n\n```\n\(lines.joined(separator: "\n"))\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        #expect(list.engine.segmented[editing.document.leaves[1].id]?.segmentCount == 3)
        list.engine.scroll(toLeaf: 1, segment: 1, offset: 100)
        let text = DocumentText(editing.document)
        let visible = list.canvas.accessibilityVisibleCharacterRange()
        let block = NSRange(location: text.start(ofLeaf: 1), length: text.text(ofLeaf: 1).utf16.count)
        #expect(NSIntersectionRange(visible, block) == visible)
        #expect(visible.length < block.length / 2)
        let string = try #require(list.canvas.accessibilityString(for: visible))
        #expect(string.hasPrefix("let line\(BlockRenderer.segmentLines) ="))
        // The whole document fits, short blocks and all, when nothing's long.
        let short = Editing(Self.accessibleMarkdown)
        defer { short.close() }
        #expect(short.list.canvas.accessibilityVisibleCharacterRange() == NSRange(location: 0, length: DocumentText(short.document).length))
    }

    /// VoiceOver focusing the document gives the caret back to the block that had it, so typing goes on there.
    @Test
    func focusFromVoiceOverPutsTheCaretBack() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        editing.place(1, 3)
        editing.window.makeFirstResponder(nil)
        #expect(!editing.list.canvas.isAccessibilityFocused())
        editing.list.canvas.setAccessibilityFocused(true)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 3))
        editing.type("x")
        #expect(editing.text(1).hasPrefix("We xleave"))
    }
}
