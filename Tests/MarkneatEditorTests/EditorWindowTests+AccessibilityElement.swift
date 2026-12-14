import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The canvas as VoiceOver and assistive apps use it: the keyboard its focus takes back, its menu, its value set, and text
/// put in through it.
extension EditorWindowTests {
    /// VoiceOver's focus gives the block that had the keyboard its selection back as it was, not a caret at its start.
    @Test
    func focusFromVoiceOverKeepsASelectionInABlock() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        editing.place(1, 3)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 3, length: 5))
        editing.window.makeFirstResponder(nil)
        editing.list.canvas.setAccessibilityFocused(true)
        #expect(editing.focused === view)
        #expect(view.selectedRange() == NSRange(location: 3, length: 5))
    }

    /// Scrolled away from the caret, VoiceOver's focus puts it in the first block on screen, where the person is reading,
    /// rather than scrolling back to it; with no caret placed yet too.
    @Test(arguments: [true, false])
    func focusFromVoiceOverKeepsTheScroll(placed: Bool) throws {
        let markdown = (0..<40).map { "Paragraph \($0) of the document." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let list = editing.list
        if placed {
            editing.place(0, 4)
        }
        editing.window.makeFirstResponder(nil)
        list.engine.scroll(toLeaf: 5)
        // Off screen, but still mounted.
        let first = try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: 0)]?.view.textBlock)
        #expect(first.frameInList.maxY <= list.engine.visibleTop)
        let shown = list.contentView.bounds.origin
        let top = try #require(list.engine.mounted.values.filter { $0.view.frameInList.minY >= list.engine.visibleTop - 0.5 }.map(\.leaf).min())
        list.canvas.setAccessibilityFocused(true)
        #expect(editing.caret == DocumentPosition(index: top, offset: 0))
        #expect(list.contentView.bounds.origin == shown)
    }

    /// Scrolled into a block taller than the view, VoiceOver's focus puts the caret at its first character on screen,
    /// rather than scrolling back to its start.
    @Test
    func focusFromVoiceOverInATallBlockKeepsTheScroll() throws {
        let editing = Editing(String(repeating: "Words that wrap onto many lines. ", count: 300) + "\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        editing.window.makeFirstResponder(nil)
        list.engine.scroll(toLeaf: 0, offset: 1_000)
        let shown = list.contentView.bounds.origin
        list.canvas.setAccessibilityFocused(true)
        #expect(list.contentView.bounds.origin == shown)
        let caret = try #require(editing.caret)
        #expect(caret.index == 0 && caret.offset > 0)
    }

    /// Scrolled into rendered HTML taller than the view, VoiceOver's focus leaves it rendered, the canvas taking the
    /// keyboard, rather than showing its source, which would move the reader's place.
    @Test
    func focusFromVoiceOverLeavesTallRenderedHTML() throws {
        let words = String(repeating: "Words that wrap onto many lines. ", count: 300)
        let editing = Editing("<p align=\"center\">\(words)</p>\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        #expect(list.engine.showsRendered(editing.document.leaves[0]))
        editing.window.makeFirstResponder(nil)
        list.engine.scroll(toLeaf: 0, offset: 1_000)
        let shown = list.contentView.bounds.origin
        list.canvas.setAccessibilityFocused(true)
        #expect(list.engine.showsRendered(editing.document.leaves[0]))
        #expect(list.contentView.bounds.origin == shown)
        #expect(editing.window.firstResponder === list.canvas)
    }

    /// In a read-only file, VoiceOver's focus gives the canvas the keyboard, with no caret and no scroll, and Show Menu
    /// says no menu shows; so it does with the keyboard elsewhere.
    @Test
    func focusAndShowMenuInAReadOnlyFile() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        editing.window.makeFirstResponder(nil)
        #expect(!canvas.accessibilityPerformShowMenu())
        editing.list.isEditable = false
        let shown = editing.list.contentView.bounds.origin
        canvas.setAccessibilityFocused(true)
        #expect(editing.window.firstResponder === canvas)
        #expect(editing.list.contentView.bounds.origin == shown)
        #expect(!canvas.accessibilityPerformShowMenu())
    }

    /// A match the find bar selected goes into its block's view as VoiceOver's focus comes back to the document, where
    /// typing goes on from it.
    @Test
    func focusFromVoiceOverTakesAFoundMatch() throws {
        let editing = Editing(Self.accessibleMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        try Self.focusFindBar(editing)
        let match = Self.match("leave", inLeaf: 1, editing)
        editing.list.engine.selectFound(match)
        #expect(editing.list.engine.selection != nil)
        editing.list.canvas.setAccessibilityFocused(true)
        #expect(editing.list.engine.selection == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 3, length: 5))
        #expect(editing.list.canvas.accessibilitySelectedTextRange() == match)
    }

    /// The value is settable while the file is, so VoiceOver calls the canvas "edit text"; a value set changes only the
    /// text that differs, typed over, so a style over it and the blocks around it stay.
    @Test
    func aValueSetChangesOnlyWhatDiffers() throws {
        let editing = Editing("# Trip\n\nWe leave **Friday**.\n\n```\nlet a = 1\n```\n\nBack soon.\n")
        defer { editing.close() }
        let canvas = editing.list.canvas
        #expect(canvas.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilityValue(_:))))
        let value = try #require(canvas.accessibilityValue() as? String)
        canvas.setAccessibilityValue(value.replacingOccurrences(of: "Friday", with: "Monday"))
        #expect(editing.markdown == "# Trip\n\nWe leave **Monday**.\n\n```\nlet a = 1\n```\n\nBack soon.\n")
        editing.list.isEditable = false
        #expect(!canvas.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilityValue(_:))))
    }

    /// A value set makes its one change, where the value puts it: blocks out (a line, the last ones, all of them), the
    /// ones around them as they were; text inside a block, a character it lands inside taken whole; a deletion across a
    /// style's edge. One plain text can't make without changing what it doesn't say is refused, the document as it was:
    /// lines put in between blocks (taking some block's kind, an item's box), a block split, changes in two places
    /// with a style between, an image in the way, a line put in a table's cell, a carriage return as well as a line feed.
    @Test(arguments: [
        ("a\n\nb\n", "a", "a\n"),
        ("a\n\nb\n", "", ""),
        ("Intro\n\n## Section\n\nText.\n", "Intro\nText.", "Intro\n\nText.\n"),
        ("Buy milk\n\nBuy eggs\n", "Buy eggs", "Buy eggs\n"),
        ("\u{1F469}\u{200D}\u{1F4BB} dev\n", "\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB} dev", "\u{1F469}\u{1F3FD}\u{200D}\u{1F4BB} dev\n"),
        ("See **this** now.\n", "See now.", "See now.\n"),
        ("-5 degrees\n", "- 5 degrees", "\\- 5 degrees\n"),
        ("Body.\n\n## Section\n", "Body.\nMore.\nSection", "Body.\n\n## Section\n"),
        ("- [x] Ship it\n- [ ] Next\n", "Plan it\nShip it\nNext", "- [x] Ship it\n- [ ] Next\n"),
        ("Title here.\n", "Title\nhere.", "Title here.\n"),
        ("# Trip\n\nBack.\n", "Note\rTrip\nBack.", "# Trip\n\nBack.\n"),
        ("One **two** three.\n", "Uno two tres.", "One **two** three.\n"),
        ("One two\nthree four.\n", "Uno two three cuatro.", "One two\nthree four.\n"),
        ("See ![cat](cat.png) here.\n", "See  here.", "See ![cat](cat.png) here.\n"),
        ("| A | B |\n| --- | --- |\n| x | y |\n", "A\tB\n\nx\ty\nAfter.", "| A | B |\n| --- | --- |\n| x | y |\n")
    ])
    func aValueSetMakesOneChange(_ markdown: String, value: String, expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.list.canvas.setAccessibilityValue(value)
        #expect(editing.markdown == expected)
    }

    /// A value set clearing the document leaves its one empty block with the caret, where typing goes.
    @Test
    func aValueSetClearingTheDocumentLeavesTheCaret() throws {
        let editing = Editing("a\n\nb\n")
        defer { editing.close() }
        editing.list.canvas.setAccessibilityValue("")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 0))
        editing.type("x")
        #expect(editing.markdown == "x\n")
    }

    /// A value set with the find bar holding the keyboard, or the canvas holding it with nothing selected, goes in, the
    /// document taking the keyboard for it.
    @Test
    func aValueSetTakesTheKeyboard() throws {
        let editing = Editing("Body.\n")
        defer { editing.close() }
        editing.place(0, 0)
        try Self.focusFindBar(editing)
        editing.list.canvas.setAccessibilityValue("Start Body.")
        #expect(editing.markdown == "Start Body.\n")
        editing.window.makeFirstResponder(editing.list.canvas)
        #expect(editing.list.engine.selection == nil && editing.caret == nil)
        editing.list.canvas.setAccessibilityValue("Now Start Body.")
        #expect(editing.markdown == "Now Start Body.\n")
    }

    /// A value set that differs at its end, where the value's limit cut a character in two, changes nothing: the
    /// character runs past the value, where the new text has nothing to match it.
    @Test
    func aValueSetAtACutCharacterChangesNothing() throws {
        let markdown = String(repeating: "a", count: BlockListView.accessibilityValueLimit - 1) + "😀 tail.\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        var value = Array(try #require(canvas.accessibilityValue() as? String).utf16)
        #expect(value.count == BlockListView.accessibilityValueLimit)
        value[value.count - 1] = 0x62
        canvas.setAccessibilityValue(String(decoding: value, as: UTF16.self))
        #expect(editing.markdown == markdown)
        // Nor does one adding text at a cut between plain characters, past which the value doesn't reach to place it.
        let plain = String(repeating: "a", count: BlockListView.accessibilityValueLimit - 5) + " tail of the text.\n"
        let cut = Editing(plain)
        defer { cut.close() }
        let cutValue = try #require(cut.list.canvas.accessibilityValue() as? String)
        cut.list.canvas.setAccessibilityValue(cutValue + "More")
        #expect(cut.markdown == plain)
    }

    /// Text put in over a selection starting at rendered HTML (Writing Tools' Replace over Select All) takes it whole,
    /// as typing over it would, and goes in where it was.
    @Test
    func textInsertedOverRenderedHTMLGoesIn() throws {
        let editing = Editing("<p align=\"center\">Logo</p>\n\nBody text.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 10))
        editing.list.canvas.setAccessibilitySelectedText("Summary.")
        #expect(editing.markdown == "Summary.\n")
    }

    /// Text put in over part of a block too large to show whole, where the list holds the selection, goes in as typed
    /// over it: the block, edited, shows whole and takes the caret.
    @Test
    func textInsertedInABlockTooLargeToShowWholeGoesIn() throws {
        let code = (0..<(BlockRenderer.segmentLines * 2)).map { "line \($0) of the code block, long enough to need segments" }
        let markdown = "Intro.\n\n```\n" + code.joined(separator: "\n") + "\n```\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 5), focus: DocumentPosition(index: 1, offset: 9))
        editing.list.canvas.setAccessibilitySelectedText("X")
        #expect(editing.markdown == markdown.replacingOccurrences(of: "line 0 of the", with: "line X the"))
    }

    /// A line feed an assistive app inserts at the end of a list item holding nested blocks starts an item after them,
    /// as Return does, rather than being refused with a beep.
    @Test
    func aLineFeedInsertedAtAnItemsEndStartsAnItem() throws {
        let editing = Editing("- Intro here\n  - nested a\n- next\n")
        defer { editing.close() }
        editing.place(0, 10)
        editing.list.canvas.setAccessibilitySelectedText("\nMore")
        #expect(editing.markdown == "- Intro here\n  - nested a\n- More\n- next\n")
        #expect(editing.caret == DocumentPosition(index: 2, offset: 4))
    }

    /// Lines put in over a selection ending in a nested item go in as typed over it: the item's rest joins the first
    /// line's item, and the lines after start items past it, leaving no item without its first block.
    @Test
    func linesInsertedOverNestedItemsGoInAsTyped() throws {
        let editing = Editing("- a1\n  - b1\n    - nested\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 1), focus: DocumentPosition(index: 1, offset: 2))
        editing.list.canvas.setAccessibilitySelectedText("x\ny\nz")
        #expect(editing.markdown == "- ax\n  - nested\n- y\n- z\n")
    }

    /// Text put in over a selection holding code goes in where the selection was, its deletion and the text one undo
    /// step.
    @Test
    func textInsertedOverCodeUndoesAsOneStep() throws {
        let markdown = "One para here.\n\nTwo para here.\n\n```\ncode\n```\n\nThree para here.\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 4), focus: DocumentPosition(index: 3, offset: 5))
        editing.list.canvas.setAccessibilitySelectedText("summed\nup")
        #expect(editing.markdown == "One para here.\n\nTwo summed\n\nup para here.\n")
        editing.list.undo()
        #expect(editing.markdown == markdown)
    }

    /// VoiceOver reads a table cell's links and images as elements, as it does a paragraph's, and a service reads a
    /// cell's image as its Markdown.
    @Test
    func cellsLinksAndImagesRead() throws {
        let editing = Editing("| A | B |\n| --- | --- |\n| [Apple](https://apple.com) | ![cat](cat.png) x |\n")
        defer { editing.close() }
        let text = DocumentText(editing.document)
        let row = text.start(ofLeaf: 2)
        let string = try #require(editing.list.accessibilityAttributedText(in: NSRange(location: row, length: text.text(ofLeaf: 2).utf16.count)))
        let link = string.attribute(.accessibilityLink, at: 0, effectiveRange: nil) as? InlineAccessibilityElement
        #expect(link?.accessibilityLabel() == "Apple" && link?.range == NSRange(location: row, length: 5))
        let image = string.attribute(.accessibilityAttachment, at: 6, effectiveRange: nil) as? InlineAccessibilityElement
        #expect(image?.accessibilityRole() == .image && image?.accessibilityLabel() == "cat")
        editing.list.engine.select(anchor: DocumentPosition(index: 2, offset: 6), focus: DocumentPosition(index: 2, offset: 9))
        #expect(editing.list.servicesText() == "![cat](cat.png) x")
    }
}
