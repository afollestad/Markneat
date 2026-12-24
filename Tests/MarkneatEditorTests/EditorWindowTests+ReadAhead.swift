import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A paragraph shown in segments is parsed as the caret lands in it, so its first key doesn't wait for that.
extension EditorWindowTests {
    @Test
    func theCaretLandingInALongParagraphReadsItAhead() async {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(1, 0)
        #expect(engine.readAhead == nil)
        #expect(editing.document.wantsReadAhead(ofLeaf: 0))
        editing.place(0, 10)
        await engine.readAhead?.task.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 0))
        #expect(engine.readAhead == nil)
        let opened = editing.document
        editing.type("x")
        #expect(editing.text(0).hasPrefix("w0 w1 w2 wx3 w4"))
        // Let go of once typed in: undo steps hold the documents that share it.
        #expect(opened.wantsReadAhead(ofLeaf: 0))
    }

    @Test
    func aFileTurnedWritableReadsTheCaretsLongParagraphAhead() {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        editing.list.isEditable = false
        editing.list.tile()
        editing.window.makeFirstResponder(engine.mounted[0]?.view.textBlock)
        #expect(engine.readAhead == nil)
        editing.list.isEditable = true
        #expect(engine.readAhead != nil)
    }

    /// Moving on through its segments goes on with the one parse.
    @Test
    func theCaretMovingThroughALongParagraphReadsItOnce() async {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        editing.place(0, 10)
        let first = editing.list.engine.readAhead?.task
        #expect(first != nil)
        editing.place(0, 10_000)
        #expect(editing.list.engine.readAhead?.task == first)
        await first?.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 0))
    }

    @Test
    func anEditElsewhereReadsTheCaretsLongParagraphAheadAgain() async {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        let engine = editing.list.engine
        editing.place(0, 10)
        await engine.readAhead?.task.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 0))
        engine.commitEdit(touching: 1) { _ = $0.replaceText(in: 0..<0, ofLeaf: 1, with: "x") }
        await engine.readAhead?.task.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 0))
    }

    /// Undoing what was typed leaves the paragraph as the file has it, and the next key waiting for the parse again.
    @Test
    func undoingReadsALongParagraphAheadAgain() async {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        editing.place(0, 10)
        editing.type("x")
        #expect(editing.list.engine.readAhead == nil)
        editing.controller.undoManager.undo()
        #expect(!editing.document.leaves[0].isDirty)
        await editing.list.engine.readAhead?.task.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 0))
    }

    @Test
    func aReloadWithTheCaretInALongParagraphReadsItAhead() async {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        editing.place(0, 10)
        let reloaded = MarkdownParser.parse(SourceBuffer("New.\n\n" + Self.segmentedParagraph)).adoptingIdentities(from: editing.document)
        editing.list.setDocument(reloaded)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 10))
        await editing.list.engine.readAhead?.task.value
        #expect(!editing.document.wantsReadAhead(ofLeaf: 1))
    }

    /// The first key after a save goes into the document the save gave, which kept what its check read.
    @Test
    func theKeyAfterASaveStartsFromWhatTheSaveRead() {
        let editing = Editing(Self.segmentedParagraph)
        defer { editing.close() }
        editing.place(0, 10)
        editing.type("x")
        var session = MarkdownSerializer.serialize(editing.document).document
        #expect(!session.leaves[0].isDirty)
        var parses = true
        editing.controller.commit = { change, _ in
            parses = session.wantsReadAhead(ofLeaf: 0)
            change(&session)
            return session
        }
        editing.type("y")
        #expect(!parses)
        #expect(editing.text(0).hasPrefix("w0 w1 w2 wxy3 w4"))
    }
}
