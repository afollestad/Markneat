import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The selection after Find's Replace and Replace All: the match replaced is a caret after what replaced it, and
/// anything else stays on its text, with either the document or the find bar holding the keyboard.
extension EditorWindowTests {
    /// A caret or selection the list holds as a text view would: in its block, or, while the find bar has the keyboard,
    /// as the list's selection, which the block takes when the bar closes.
    private static func expectSelected(_ range: NSRange, inLeaf leaf: Int, _ editing: Editing, barHasKeyboard: Bool) {
        if barHasKeyboard {
            let start = DocumentPosition(index: leaf, offset: range.location)
            let end = DocumentPosition(index: leaf, offset: NSMaxRange(range))
            #expect(editing.list.engine.selection == DocumentSelection(anchor: start, focus: end))
            editing.list.isFindBarVisible = false
        }
        #expect(editing.caret?.index == leaf && editing.focused?.selectedRange() == range)
    }

    /// A replaced match leaves a caret after what replaced it, as a text view does; Replace All, after the replacement of
    /// the match selected.
    @Test(arguments: [false, true])
    func aReplacedMatchLeavesTheCaretAfterIt(barHasKeyboard: Bool) throws {
        let editing = Editing("A cat sat. A cat ran.\n\nNo cat here, the cat.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 0)
        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        let second = Self.match("cat", inLeaf: 0, editing, occurrence: 1)
        client.selectedRanges = [NSValue(range: second)]
        client.replaceCharacters(in: second, with: "bird")
        #expect(editing.text(0) == "A cat sat. A bird ran.")
        Self.expectSelected(NSRange(location: 17, length: 0), inLeaf: 0, editing, barHasKeyboard: barHasKeyboard)

        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        let ranges = [
            Self.match("cat", inLeaf: 1, editing, occurrence: 1), Self.match("cat", inLeaf: 1, editing), Self.match("cat", inLeaf: 0, editing)
        ]
        client.selectedRanges = [NSValue(range: ranges[1])]
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["a dog", "a dog", "a dog"]))
        for range in ranges {
            client.replaceCharacters(in: range, with: "a dog")
        }
        client.didReplaceCharacters()
        #expect(editing.text(1) == "No a dog here, the a dog.")
        Self.expectSelected(NSRange(location: 8, length: 0), inLeaf: 1, editing, barHasKeyboard: barHasKeyboard)
    }

    /// Through replacements elsewhere, a selection stays on its text, past what went in before it in its block, and a
    /// caret inside text replaced goes after what replaced it.
    @Test(arguments: [false, true])
    func aSelectionGoesWithItsTextThroughReplacements(barHasKeyboard: Bool) throws {
        let editing = Editing("A cat sat. A bird ran.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 0)
        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        if barHasKeyboard {
            client.selectedRanges = [NSValue(range: Self.match("ran", inLeaf: 0, editing))]
        } else {
            // Made backward, it stays so.
            editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 21), focus: DocumentPosition(index: 0, offset: 18))
        }
        let cat = Self.match("cat", inLeaf: 0, editing)
        #expect(client.shouldReplaceCharacters(inRanges: [NSValue(range: cat)], with: ["x"]))
        client.replaceCharacters(in: cat, with: "x")
        client.didReplaceCharacters()
        #expect(editing.text(0) == "A x sat. A bird ran.")
        Self.expectSelected(NSRange(location: 16, length: 3), inLeaf: 0, editing, barHasKeyboard: barHasKeyboard)
        if !barHasKeyboard {
            #expect(editing.focused?.anchorLocation == 19)
        }

        editing.place(0, 13)
        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        let bird = Self.match("bird", inLeaf: 0, editing)
        #expect(client.shouldReplaceCharacters(inRanges: [NSValue(range: bird)], with: ["eagle"]))
        client.replaceCharacters(in: bird, with: "eagle")
        client.didReplaceCharacters()
        #expect(editing.text(0) == "A x sat. A eagle ran.")
        Self.expectSelected(NSRange(location: 16, length: 0), inLeaf: 0, editing, barHasKeyboard: barHasKeyboard)
    }

    /// A caret or selection held in a block scrolled away comes back in it after Replace All, where the person was, and
    /// the view stays where it is; blocks selected whole stay selected.
    @Test(arguments: [false, true])
    func aPlaceScrolledAwayComesBackAfterReplaceAll(barHasKeyboard: Bool) throws {
        let editing = Editing("A cat sat here.\n\n" + (1...120).map { "Paragraph \($0) of filler, a cat too." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        let list = editing.list
        let client = list.findClient
        editing.place(0, 0)
        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        client.selectedRanges = [NSValue(range: Self.match("cat", inLeaf: 0, editing))]
        list.engine.scroll(toLeaf: 100, offset: 0)
        list.engine.tileBlocks()
        let top = list.contentView.bounds.minY
        let ranges = [Self.match("cat", inLeaf: 110, editing), Self.match("cat", inLeaf: 100, editing), Self.match("cat", inLeaf: 0, editing)]
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["dog", "dog", "dog"]))
        for range in ranges {
            client.replaceCharacters(in: range, with: "dog")
        }
        client.didReplaceCharacters()
        #expect(editing.text(0) == "A dog sat here.")
        #expect(abs(list.contentView.bounds.minY - top) < 0.5)
        Self.expectSelected(NSRange(location: 5, length: 0), inLeaf: 0, editing, barHasKeyboard: barHasKeyboard)
        editing.type("!")
        #expect(editing.text(0) == "A dog! sat here.")

        list.engine.selectBlocks(BlockSelection(anchor: 1, focus: 2))
        let more = [Self.match("cat", inLeaf: 2, editing), Self.match("cat", inLeaf: 1, editing)]
        #expect(client.shouldReplaceCharacters(inRanges: more.map { NSValue(range: $0) }, with: ["owl", "owl"]))
        for range in more {
            client.replaceCharacters(in: range, with: "owl")
        }
        client.didReplaceCharacters()
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 2) && list.engine.selection == nil)
        // Undo and redo put them back selected alike.
        editing.controller.undoManager.undo()
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 2))
        editing.controller.undoManager.redo()
        #expect(list.engine.blockSelection == BlockSelection(anchor: 1, focus: 2))
    }

    /// Replace All touching nothing in the block with the keyboard (its All button leaves the keyboard there) leaves its
    /// selection as it was: a composition's clause where the input method put it.
    @Test
    func replaceAllElsewhereLeavesTheKeyboardsBlockAsItWas() throws {
        let editing = Editing("Two\n\nA cat sat.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 3)
        let view = try #require(editing.focused)
        view.setMarkedText("かな", selectedRange: NSRange(location: 0, length: 1), replacementRange: NSRange(location: NSNotFound, length: 0))
        let before = view.selectedRange()
        let cat = Self.match("cat", inLeaf: 1, editing)
        #expect(client.shouldReplaceCharacters(inRanges: [NSValue(range: cat)], with: ["dog"]))
        client.replaceCharacters(in: cat, with: "dog")
        client.didReplaceCharacters()
        #expect(editing.text(1) == "A dog sat.")
        #expect(editing.focused === view && view.hasMarkedText() && view.selectedRange() == before)
        view.unmarkText()
        #expect(editing.text(0) == "Twoかな")
    }

    /// A match in HTML find showed the source of leaves the caret after what replaced it in that source, with the
    /// document or the find bar holding the keyboard (with the app's session, `SnapshotTests+FindReplace.swift`).
    @Test(arguments: [false, true])
    func aReplacementInHTMLsSourceLeavesTheCaretThere(barHasKeyboard: Bool) throws {
        let editing = Editing("Intro.\n\n<div class=\"note\">a fox here</div>\n\nAfter it.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 0)
        if barHasKeyboard {
            try Self.focusFindBar(editing)
        }
        let fox = Self.match("fox", inLeaf: 1, editing)
        client.selectedRanges = [NSValue(range: fox)]
        #expect(Self.view(editing, leaf: 1)?.string.hasPrefix("<div") == true)
        client.replaceCharacters(in: fox, with: "cat")
        #expect(editing.markdown == "Intro.\n\n<div class=\"note\">a cat here</div>\n\nAfter it.\n")
        let source = "<div class=\"note\">a cat"
        Self.expectSelected(NSRange(location: source.utf16.count, length: 0), inLeaf: 1, editing, barHasKeyboard: barHasKeyboard)
        #expect(editing.focused?.string.hasPrefix("<div") == true)
    }

    /// The next ↓ after a Replace starts from the caret it left, not the column ↓ kept before the search.
    @Test
    func downAfterAReplaceStartsFromItsCaret() {
        let editing = Editing("a\n\nThe quick brown fox.\n\nThe lazy brown dog sat here.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 0)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        let fox = Self.match("fox", inLeaf: 1, editing)
        client.selectedRanges = [NSValue(range: fox)]
        client.replaceCharacters(in: fox, with: "cat")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 19))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 2 && (editing.caret?.offset ?? 0) > 15)
    }

    /// Replace with only a caret selected (pressed again after a replacement) puts its text in there, and the caret
    /// after it, as a text view does.
    @Test
    func replacingAtACaretLeavesTheCaretAfterIt() {
        let editing = Editing("A cat sat.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        editing.place(0, 5)
        client.replaceCharacters(in: client.firstSelectedRange, with: "dog")
        #expect(editing.text(0) == "A catdog sat.")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 8))
    }
}
