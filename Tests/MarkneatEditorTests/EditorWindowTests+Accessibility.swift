import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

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
        #expect(editing.list.mounted.values.allSatisfy { !$0.view.isAccessibilityElement() })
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
        #expect(editing.list.selection == selection)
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
        let paragraph = try #require(editing.list.mounted[editing.list.index.firstItem(ofLeaf: 1)]?.view)
        let shown = editing.window.convertToScreen(paragraph.convert(paragraph.bounds, to: nil))
        let word = canvas.accessibilityFrame(for: NSRange(location: text.start(ofLeaf: 1) + 3, length: 5))
        #expect(!word.isEmpty && shown.insetBy(dx: -1, dy: -1).contains(word))
        let range = canvas.accessibilityRange(for: NSPoint(x: word.midX, y: word.midY))
        #expect(range.location >= text.start(ofLeaf: 1) + 3 && NSMaxRange(range) <= text.start(ofLeaf: 1) + 8)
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

    /// The value stops before a block too long to read on each edit, though its text still reads by range.
    @Test
    func theValueStopsBeforeALongBlock() throws {
        let code = (0..<4_000).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let editing = Editing("Intro.\n\n```\n\(code)\n```\n\nAfter.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        #expect(editing.document.leaves[1].summary.displayLength >= LeafTextCache.threshold)
        #expect(canvas.accessibilityValue() as? String == "Intro.\n")
        let text = DocumentText(editing.document)
        let line = try #require(text.range(ofLine: 3))
        #expect(canvas.accessibilityString(for: NSRange(line)) == "let value2 = 2\n")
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
