import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Commands and input-method calls that meet a composition under way in the rendered view: Redo, Cut, Copy, and a
/// composition emptied (cancelled, backspaced out, or reconverted), each as a real input method makes them.
extension EditorWindowTests {
    private static let nowhere = NSRange(location: NSNotFound, length: 0)

    /// Redo waits for a composition to end, as TextEdit's does: landing it would be an edit, which leaves nothing to
    /// redo, so ⇧⌘Z would only take the composition from the input method.
    @Test
    func redoWaitsForACompositionToEnd() throws {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.type("x")
        editing.list.undo()
        #expect(editing.text(0) == "Hello")
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        let redo = NSMenuItem(title: "Redo", action: #selector(TextBlockView.redo(_:)), keyEquivalent: "")
        #expect(view.validateUserInterfaceItem(redo) == false)
        view.redo(nil)
        #expect(view.hasMarkedText())
        #expect(editing.text(0) == "Hello")

        view.unmarkText()
        #expect(editing.text(0) == "Helloか")
        let undo = NSMenuItem(title: "Undo", action: #selector(TextBlockView.undo(_:)), keyEquivalent: "")
        #expect(view.validateUserInterfaceItem(undo) == true)

        // So it does for what an emptied composition left, not yet read back (an edit of its own, too).
        let emptied = Editing("Hello\n")
        defer { emptied.close() }
        emptied.place(0, 5)
        emptied.type("x")
        emptied.list.undo()
        let other = try #require(emptied.focused)
        other.setSelectedRange(NSRange(location: 1, length: 3))
        other.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        other.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        #expect(other.validateUserInterfaceItem(redo) == false)
        other.redo(nil)
        #expect(emptied.text(0) == "Hello")
    }

    /// Cut while an input method converts cuts what shows selected (the clause it converts, which it selects in the
    /// view) once the composition has landed, as one step undo puts back; Copy copies it and leaves the composition be.
    @Test
    func cutAndCopyWhileConvertingTakeTheClauseShownSelected() throws {
        let editing = Editing("Three.\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.place(0, 6)
        let view = try #require(editing.focused)
        // With only a caret in the composition, there's nothing to cut, and the composition is left be.
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.nowhere)
        view.cut(nil)
        #expect(view.hasMarkedText())
        #expect(editing.text(0) == "Three.")
        view.setMarkedText("日本語わ", selectedRange: NSRange(location: 0, length: 4), replacementRange: Self.nowhere)
        #expect(view.selectedRange() == NSRange(location: 6, length: 4))
        view.copy(nil)
        #expect(board.pasteboard.string(forType: .string) == "日本語わ")
        #expect(view.hasMarkedText())
        #expect(editing.text(0) == "Three.")

        board.pasteboard.clearContents()
        view.setMarkedText("日本語は", selectedRange: NSRange(location: 3, length: 1), replacementRange: Self.nowhere)
        view.cut(nil)
        #expect(board.pasteboard.string(forType: .string) == "は")
        #expect(!view.hasMarkedText())
        #expect(view.string == "Three.日本語")
        #expect(editing.text(0) == "Three.日本語")
        editing.list.undo()
        #expect(editing.text(0) == "Three.日本語は")
    }

    /// Cancelling a reconversion changes nothing: the input method empties its composition, marks the text again, then
    /// puts it back as it was (Kotoeri's ⌃⇧R, then Esc), which lands neither as the text deleted and typed again nor as
    /// an undo step.
    @Test
    func cancellingAReconversionChangesNothing() async throws {
        let editing = Editing("やま and more.\n")
        defer { editing.close() }
        editing.place(0, 2)
        let view = try #require(editing.focused)
        // ⌃⇧R: what's reconverted is marked in its place, then the composition starts again over it.
        view.setMarkedText("ま", selectedRange: NSRange(location: 0, length: 1), replacementRange: NSRange(location: 1, length: 1))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("ま", selectedRange: NSRange(location: 0, length: 1), replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        #expect(view.hasMarkedText())
        #expect(editing.text(0) == "やま and more.")
        // Esc.
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("ま", selectedRange: NSRange(location: 0, length: 1), replacementRange: Self.nowhere)
        view.insertText("ま", replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        #expect(!view.hasMarkedText())
        #expect(!editing.list.engine.isComposing)
        #expect(editing.text(0) == "やま and more.")
        #expect(editing.controller.undoManager.canUndo == false)

        // Converted otherwise instead, it's one step, whose undo puts back what was selected before.
        view.setSelectedRange(NSRange(location: 0, length: 2))
        view.setMarkedText("ま", selectedRange: NSRange(location: 0, length: 1), replacementRange: NSRange(location: 1, length: 1))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("ま", selectedRange: NSRange(location: 0, length: 1), replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        view.setMarkedText("間", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("間", replacementRange: Self.nowhere)
        #expect(editing.text(0) == "や間 and more.")
        editing.list.undo()
        #expect(editing.text(0) == "やま and more.")
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 2))
    }

    /// Reconverting text keeps the spans it was in, wherever the caret was: cancelled (Esc), it's as it was, its runs'
    /// own attributes back (half a link, text in two spans); converted otherwise, the new text carries what the
    /// reconverted text began with, not what typing at the caret would (outside a link, at a link's or code's end, which
    /// typing there doesn't join).
    @Test(arguments: [
        ("[やま](https://e.com) and more.\n", 2, NSRange(location: 1, length: 1), "間", "[や間](https://e.com) and more.\n"),
        ("`やま` and more.\n", 2, NSRange(location: 1, length: 1), "間", "`や間` and more.\n"),
        ("foo [やま](https://e.com) more.\n", 4, NSRange(location: 4, length: 2), "山", "foo [山](https://e.com) more.\n"),
        ("foo [やま](https://e.com) more.\n", 7, NSRange(location: 4, length: 2), "山", "foo [山](https://e.com) more.\n"),
        // Across the link's end, the new text isn't inside it, as typing over the same selection wouldn't be.
        ("[やま](https://e.com)と\n", 0, NSRange(location: 1, length: 2), "間戸", "[や](https://e.com)間戸\n"),
        ("や**ま** end.\n", 2, NSRange(location: 0, length: 2), "山", "山 end.\n")
    ])
    func reconvertingKeepsTheSpansItWasIn(source: String, caret: Int, range: NSRange, candidate: String, converted: String) async throws {
        let editing = Editing(source)
        defer { editing.close() }
        editing.place(0, caret)
        let view = try #require(editing.focused)
        let original = (view.string as NSString).substring(with: range)
        let whole = NSRange(location: 0, length: range.length)
        // ⌃⇧R: what's reconverted is marked in its place, then the composition starts again over it.
        func reconvert() async {
            view.setMarkedText(original, selectedRange: whole, replacementRange: range)
            view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
            view.setMarkedText(original, selectedRange: whole, replacementRange: Self.nowhere)
            await Self.turnRunLoop()
        }
        await reconvert()
        view.insertText(original, replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        #expect(editing.markdown == source)
        #expect(editing.controller.undoManager.canUndo == false)

        editing.place(0, caret)
        await reconvert()
        view.setMarkedText(candidate, selectedRange: NSRange(location: (candidate as NSString).length, length: 0), replacementRange: Self.nowhere)
        view.insertText(candidate, replacementRange: Self.nowhere)
        #expect(editing.markdown == converted)
    }

    /// A composition over a selection, emptied (backspaced out, or cancelled), leaves the selection's text gone from the
    /// model too, as a step undo puts back: read back once the input method's call is over, the view counting as
    /// composing until then, or as soon as a key, a command, or the keyboard leaving needs it.
    @Test
    func anEmptiedCompositionOverASelectionDeletesIt() async throws {
        let editing = Editing("Hello brave world\n\nNext.\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        #expect(view.string == "Hello world")
        #expect(editing.text(0) == "Hello brave world")
        #expect(editing.list.engine.isComposing)
        await Self.turnRunLoop()
        #expect(editing.text(0) == "Hello world")
        #expect(!editing.list.engine.isComposing)
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")

        // A key typed first joins the deletion, as one step.
        editing.place(0, 0)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        editing.type("x")
        #expect(editing.text(0) == "Hello xworld")
        #expect(!editing.list.engine.isComposing)
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")
        // With the selection the composition replaced.
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 6))

        // A command (one that commits compositions first: a save, undo, a mode switch) reads it back before it acts.
        editing.place(0, 0)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        editing.list.commitMarkedText()
        #expect(editing.text(0) == "Hello world")
        #expect(!editing.list.engine.isComposing)
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")

        // So does the keyboard leaving, before it goes.
        editing.place(0, 0)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        editing.place(1, 0)
        #expect(editing.text(0) == "Hello world")
        #expect(!editing.list.engine.isComposing)
    }

    /// A reconversion committed as another form of its text (`が` for `か\u{3099}`, equal only once normalized) lands
    /// as any other candidate would; one committed as it was keeps its hard break as written (two spaces, `<br>`, `\`),
    /// with no step to undo.
    @Test(arguments: [
        ("foo か\u{3099}\n", 4, NSRange(location: 4, length: 2), "が", "foo が\n"),
        ("[か\u{3099}](https://e.com)x more.\n", 0, NSRange(location: 0, length: 2), "が", "[が](https://e.com)x more.\n"),
        ("やま\\\nかわ\n", 0, NSRange(location: 1, length: 3), "ま\u{2028}か", "やま\\\nかわ\n"),
        ("やま<br>かわ\n", 0, NSRange(location: 1, length: 3), "ま\u{2028}か", "やま<br>かわ\n"),
        ("やま  \nかわ\n", 0, NSRange(location: 1, length: 3), "ま\u{2028}か", "やま  \nかわ\n")
    ])
    func aReconversionLandsAsItsTextIsCommitted(source: String, caret: Int, range: NSRange, committed: String, result: String) async throws {
        let editing = Editing(source)
        defer { editing.close() }
        editing.place(0, caret)
        let view = try #require(editing.focused)
        let original = (view.string as NSString).substring(with: range)
        let whole = NSRange(location: 0, length: range.length)
        view.setMarkedText(original, selectedRange: whole, replacementRange: range)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText(original, selectedRange: whole, replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        view.insertText(committed, replacementRange: Self.nowhere)
        await Self.turnRunLoop()
        // Byte for byte: Swift's `==` takes `が` for `か\u{3099}`.
        #expect(Array(editing.markdown.utf8) == Array(result.utf8))
        #expect(editing.controller.undoManager.canUndo == (Array(result.utf8) != Array(source.utf8)))
    }

    /// An edit beginning where a composition emptied this turn ended takes it up again, as a reconversion does; one
    /// elsewhere (the caret moved) begins a step of its own, which takes the emptied one's change along.
    @Test
    func anEditAfterAnEmptiedCompositionBeginsWhereItIs() throws {
        let editing = Editing("Hello brave world\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        // Emptied over "brave ", then composed over "Hello" in the same turn: one step, whose undo puts back the
        // selection the second composition replaced.
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setSelectedRange(NSRange(location: 0, length: 5))
        view.setMarkedText("字", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("字", replacementRange: Self.nowhere)
        #expect(editing.text(0) == "字 world")
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 5))

        // Emptied twice in a turn, the second place is the one a composition takes up again.
        editing.place(0, 0)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: Self.nowhere)
        view.setMarkedText("き", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        view.insertText("き", replacementRange: Self.nowhere)
        #expect(editing.text(0) == "Hello きworld")
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")
        #expect(editing.focused?.selectedRange() == NSRange(location: 6, length: 6))
    }

    /// A click as a composition lands, one character closing Markdown (a dead key's still waiting), puts the caret where
    /// the click was in the text it saw: before the Markdown, in the text it styles, or after it, and on either side of
    /// the closing key where it stays (`'` after `_so_`).
    @Test(arguments: [
        (" *so", "*", "Say so then more.", 2, 2), (" *so", "*", "Say so then more.", 4, 4), (" *so", "*", "Say so then more.", 5, 4),
        (" *so", "*", "Say so then more.", 6, 5), (" *so", "*", "Say so then more.", 8, 6), (" *so", "*", "Say so then more.", 14, 12),
        (" _so_", "'", "Say so' then more.", 5, 4), (" _so_", "'", "Say so' then more.", 7, 6), (" _so_", "'", "Say so' then more.", 8, 6),
        (" _so_", "'", "Say so' then more.", 9, 7), (" _so_", "'", "Say so' then more.", 15, 13)
    ])
    func aClickAsACompositionClosesMarkdownPutsTheCaretWhereItWas(typed: String, composed: String, shown: String, clicked: Int, caret: Int) throws {
        let editing = Editing("Say then more.\n")
        defer { editing.close() }
        editing.place(0, 3)
        for character in typed {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText(composed, selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        try editing.clickText(0, clicked)
        #expect(editing.markdown == "Say\(typed)\(composed) then more.\n")
        #expect(view.string == shown)
        #expect(editing.caret == DocumentPosition(index: 0, offset: caret))
    }

    /// So does a click on a link's last letter there: it shows the link's card. Held a moment (the drag's timer ticks),
    /// or slipping a point, it's still a click there: the text moved under the pointer as the composition landed.
    @Test(arguments: [(0, 0), (1, 0), (0, 1)])
    func aClickOnALinkAsACompositionClosesMarkdownShowsItsCard(ticks: Int, slip: CGFloat) throws {
        let editing = Editing("Say then [more](https://e.com).\n")
        defer { editing.close() }
        editing.place(0, 3)
        for character in " `so" {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText("`", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        try editing.clickText(0, ("Say `so` then mor" as NSString).length, ticks: ticks, slip: slip)
        #expect(editing.markdown == "Say `so` then [more](https://e.com).\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: ("Say so then mor" as NSString).length))
        #expect(editing.list.engine.linkCard != nil)
    }

    /// A composition that began an empty block takes the block's placeholder out after it as it lands: a click on the
    /// right half of its last letter puts the caret after it.
    @Test
    func aClickAsACompositionLandsInAnEmptyBlockPutsTheCaretWhereItWas() throws {
        let editing = Editing("Say.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        try editing.key(36, "\r")
        let view = try #require(editing.focused)
        view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: Self.nowhere)
        #expect(view.string == "かな\u{200B}")
        let before = editing.list.engine.caretRect(in: view, at: 1)
        let after = editing.list.engine.caretRect(in: view, at: 2)
        let point = editing.list.canvas.convert(NSPoint(x: before.minX + (after.minX - before.minX) * 0.75, y: after.midY), to: nil)
        try editing.clickText(1, at: point)
        #expect(editing.markdown == "Say.\n\nかな\n")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 2))
    }

    /// A held click before the Markdown in a cell aligned right puts the caret there too: the text before moves sideways
    /// as the Markdown comes out, though its place doesn't.
    @Test
    func aHeldClickBeforeMarkdownInARightAlignedCellPutsTheCaretThere() throws {
        let editing = Editing("| Name | A much longer count header here |\n| --- | --: |\n| apples | Say then |\n")
        defer { editing.close() }
        editing.place(2, ("apples\tSay" as NSString).length)
        for character in "`so" {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText("`", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        try editing.clickText(2, 8, ticks: 1)
        #expect(editing.markdown == "| Name | A much longer count header here |\n| --- | --: |\n| apples | Say`so` then |\n")
        #expect(view.selectedRange() == NSRange(location: 8, length: 0))
    }

    /// A drag from a press as a composition closes Markdown, past a slip, selects as any does: from where the press was
    /// in the text it saw.
    @Test
    func aDragAsACompositionClosesMarkdownSelectsFromWhereItWas() throws {
        let editing = Editing("Say then more.\n")
        defer { editing.close() }
        editing.place(0, 3)
        for character in " *so" {
            editing.type(String(character))
        }
        let view = try #require(editing.focused)
        view.setMarkedText("*", selectedRange: NSRange(location: 1, length: 0), replacementRange: Self.nowhere)
        try editing.clickText(0, 14, slip: 20)
        #expect(view.selectedRange().location == 12)
        #expect(view.selectedRange().length > 0)
    }

    /// Lets the main run loop turn once, as it does after an input method's call returns.
    static func turnRunLoop() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }
}
