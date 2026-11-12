import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Input methods in the rendered view: a composition stays out of the model while marked, lands once when committed
/// (whatever commits it: the input method, a key, undo, the view going), and is reported to the app while open.
extension EditorWindowTests {
    /// The Return key itself, as the window delivers it: ⇧Return (which macOS binds to `insertNewline:`, as Return) breaks
    /// the line within a paragraph, after landing a composition open there, and Return alone starts a new one.
    @Test
    func shiftReturnBreaksTheLineAndReturnSplits() throws {
        let editing = Editing("Hello world.\n")
        defer { editing.close() }
        editing.place(0, 5)
        editing.sendReturn(.shift)
        #expect(editing.document.leaves.count == 1)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "Hello\\\nworld.\n")
        editing.sendReturn([])
        #expect(editing.document.leaves.count == 2)

        let composing = Editing("Hello\n")
        defer { composing.close() }
        composing.place(0, 5)
        let view = try #require(composing.focused)
        view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        composing.sendReturn(.shift)
        #expect(composing.text(0) == "Helloかな\u{2028}")
    }

    /// A composition still open when the view goes (its window closing) lands in the document first.
    @Test
    func detachingCommitsAComposition() throws {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.place(0, 5)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        editing.controller.detach(editing.list)
        #expect(editing.text(0) == "Helloか")
    }

    /// Unmarking reports the composition's end once, after its text is in the document: a reload the app holds back for
    /// the composition can't land in between and replace the document the text is going into.
    @Test
    func unmarkingReportsTheEndOnceTheTextLands() throws {
        let editing = Editing("Hello\n")
        defer { editing.close() }
        editing.place(0, 5)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        var reports: [(composing: Bool, text: String)] = []
        editing.controller.onComposingChange = { composing in
            reports.append((composing, editing.text(0)))
        }
        view.unmarkText()
        #expect(reports.map(\.composing) == [false])
        #expect(reports.first?.text == "Helloか")
    }

    /// A composition lands in its block as the keyboard leaves for another: AppKit would leave it marked there, where no
    /// key reaches it again, and the app would hold autosave and reloads for it until the next flush.
    @Test
    func movingTheKeyboardCommitsAComposition() throws {
        let editing = Editing("One\n\nTwo\n")
        defer { editing.close() }
        editing.place(0, 3)
        let composing = try #require(editing.focused)
        composing.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        var reports: [Bool] = []
        editing.controller.onComposingChange = { reports.append($0) }
        editing.place(1, 3)
        #expect(!composing.hasMarkedText())
        #expect(editing.text(0) == "Oneか")
        #expect(reports.last == false)
        editing.type("!")
        #expect(editing.text(1) == "Two!")
    }

    /// An edit that pools the caret's block finds itself in place when the main run loop turns as the keyboard moves (an
    /// input method, Japanese or Chinese, answers the input context's switch meanwhile): `updateNSView` would take any
    /// other document for a reload, and a tile would mount from half-rekeyed blocks.
    @Test
    func poolingTheCaretsBlockFindsTheEditInPlace() throws {
        let window = TurningWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        window.contentView = list
        list.isEditable = true
        let controller = EditorController()
        controller.attach(list)
        list.setDocument(MarkdownParser.parse(SourceBuffer("One\n\nTwo\n")))
        window.layoutIfNeeded()
        list.tile()
        list.placeCaret(at: DocumentPosition(index: 1, offset: 3))
        let view = try #require(window.firstResponder as? TextBlockView)
        view.insertText("!", replacementRange: view.selectedRange())
        func shown(_ leaf: Int) -> String? {
            list.document.map { PlainTextProjection.text(of: $0.content(at: leaf)) }
        }
        var seen: [String?] = []
        window.onTurn = {
            seen.append(shown(1))
            list.tileBlocks()
        }
        list.undo()
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { $0 == "Two" })
        #expect(shown(1) == "Two")
        Self.expectTiled(list)
        for (_, block) in list.mounted {
            #expect(block.view.string == shown(block.leaf))
        }
    }

    /// Undoing typing that began with an input method's composition puts the caret back where the composition began.
    @Test
    func undoingAComposedRunPutsTheCaretBack() throws {
        let editing = Editing("Hello\n\nWorld\n")
        defer { editing.close() }
        editing.place(1, 5)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.insertText("可", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editing.text(1) == "World可")
        editing.list.undo()
        #expect(editing.text(1) == "World")
        #expect(editing.caret == DocumentPosition(index: 1, offset: 5))
    }

    /// An input method's composition stays out of the model while it's marked, survives its block scrolling away,
    /// and lands once, when committed.
    @Test
    func aCompositionLandsOnceWhenCommitted() throws {
        let markdown = (0..<200).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.hasMarkedText())
        #expect(editing.text(0) == "Paragraph 0.")

        editing.list.contentView.scroll(to: NSPoint(x: 0, y: editing.list.canvas.frame.height / 2))
        editing.list.reflectScrolledClipView(editing.list.contentView)
        #expect(editing.list.mounted[0]?.view === view)
        editing.list.commitMarkedText()
        #expect(!view.hasMarkedText())
        #expect(editing.text(0) == "かなParagraph 0.")
    }

    /// A composition takes the styles of where it's composed, also after one ended uncommitted (cancelled, or unmarked
    /// by undo or a mode switch), whose attributes AppKit would otherwise hand the next: composed in bold, it stays in
    /// the bold; composed in plain text, it stays plain.
    @Test
    func aCompositionTakesTheStylesWhereItsComposed() throws {
        let editing = Editing("Plain **bold** end\n")
        defer { editing.close() }
        let nowhere = NSRange(location: NSNotFound, length: 0)
        editing.place(0, 2)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere)
        view.unmarkText()
        editing.place(0, 7)
        view.setMarkedText("仮", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.insertText("仮", replacementRange: nowhere)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "Plain **b仮old** end\n")

        editing.place(0, 8)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.unmarkText()
        editing.place(0, 1)
        view.setMarkedText("字", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.insertText("字", replacementRange: nowhere)
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "P字lain **b仮かold** end\n")
    }

    /// A composition over a selection, emptied (backspaced out, or cancelled), leaves the selection's text gone from the
    /// model too, as a step undo puts back.
    @Test
    func anEmptiedCompositionOverASelectionDeletesIt() throws {
        let editing = Editing("Hello brave world\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 6, length: 6))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "Hello world")
        #expect(editing.text(0) == "Hello world")
        editing.list.undo()
        #expect(editing.text(0) == "Hello brave world")
    }

    /// Typing right after a composition the app committed (unmarking it, as a save does) stays in the span the
    /// composition joined.
    @Test
    func typingAfterAnUnmarkedCompositionStaysInItsSpan() throws {
        let editing = Editing("a [link](http://x) b\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 2, length: 1))
        view.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        editing.list.commitMarkedText()
        editing.type("x")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "a [가xink](http://x) b\n")
    }

    /// Marked text looks as it will once committed, whatever a cancelled composition left AppKit remembering: no code
    /// background outside code, and the line spacing of the text size now in use.
    @Test
    func markedTextLooksAsItWillCommitted() throws {
        let nowhere = NSRange(location: NSNotFound, length: 0)
        let editing = Editing("a `code` b\n")
        defer { editing.close() }
        editing.place(0, 4)
        let view = try #require(editing.focused)
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: nowhere)
        editing.list.setTheme(EditorTheme(textSize: 18, accent: EditorWindowTests.accent))
        editing.place(0, 0)
        let composing = try #require(editing.focused)
        composing.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: nowhere)
        let storage = try #require(composing.textStorage)
        let marked = storage.attributes(at: 0, effectiveRange: nil)
        let plain = storage.attributes(at: 1, effectiveRange: nil)
        #expect(marked[.backgroundColor] as? NSColor == plain[.backgroundColor] as? NSColor)
        #expect(marked[.paragraphStyle] as? NSParagraphStyle == plain[.paragraphStyle] as? NSParagraphStyle)
        // Font fallback draws `か` in a CJK face; the size is the block's.
        #expect((marked[.font] as? NSFont)?.pointSize == (plain[.font] as? NSFont)?.pointSize)
    }
}

/// A window whose keyboard moves turn the run loop first, as they do under an input method: `onTurn` stands in for
/// what runs then.
private final class TurningWindow: NSWindow {
    var onTurn: (() -> Void)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        onTurn?()
        return super.makeFirstResponder(responder)
    }
}
