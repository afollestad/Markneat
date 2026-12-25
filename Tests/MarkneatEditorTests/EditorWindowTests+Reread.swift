import AppKit
import MarkneatKit
import SwiftUI
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A save that read the file back as other blocks than the view showed (`DocumentSession.rereadGeneration`): the view
/// shows them, and undo goes on, each step from before the save putting back the whole document it kept.
extension EditorWindowTests {
    /// `#` typed into an HTML block's tag, so the file reads a paragraph and another HTML block there: typing after the
    /// save undoes as before, and the steps from before it put back the documents they kept, whole, though one began in
    /// a later block than the save changed (shown from that block, the first would still show the paragraph); redo
    /// brings back the save's blocks.
    @Test
    func undoGoesOnThroughASaveReadBackAsOtherBlocks() throws {
        let file = RereadFile("<div>\nhi\n</div>\n\nAfter.\n")
        let (window, list) = try Self.host(file)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: window)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        Self.type("y", in: window)
        #expect(file.document.leaves.map(\.kind) == [.htmlBlock, .paragraph])
        #expect(file.save())
        Self.settle(window)
        #expect(file.document.leaves.map(\.kind) == [.paragraph, .htmlBlock, .paragraph])
        Self.expectShows(file, in: list)

        list.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        Self.type("z", in: window)
        #expect(file.text(2) == "zyAfter.")
        // A step made after the save puts back its block alone, as any does, not the whole document.
        let shownDocuments = list.engine.generation
        file.controller.undoManager.undo()
        #expect(file.text(2) == "yAfter.")
        #expect(list.engine.generation == shownDocuments)
        Self.expectShows(file, in: list)

        file.controller.undoManager.undo()
        #expect(file.document.leaves.map(\.kind) == [.htmlBlock, .paragraph])
        #expect(file.text(0) == "<d#iv>\nhi\n</div>")
        #expect(file.text(1) == "After.")
        Self.expectShows(file, in: list)
        file.controller.undoManager.undo()
        #expect(file.text(0) == "<div>\nhi\n</div>")
        Self.expectShows(file, in: list)

        file.controller.undoManager.redo()
        file.controller.undoManager.redo()
        #expect(file.document.leaves.map(\.kind) == [.paragraph, .htmlBlock, .paragraph])
        Self.expectShows(file, in: list)
        file.controller.undoManager.redo()
        #expect(file.text(2) == "zyAfter.")
        Self.expectShows(file, in: list)
    }

    /// Any other new document the view didn't make (a reload) still takes undo's steps with it.
    @Test
    func aReloadStillForgetsUndo() throws {
        let file = RereadFile("<div>\nhi\n</div>\n\nAfter.\n")
        file.marksRereads = false
        let (window, list) = try Self.host(file)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: window)
        #expect(file.controller.undoManager.canUndo)
        #expect(file.save())
        Self.settle(window)
        #expect(!file.controller.undoManager.canUndo)
    }

    /// A read-back landing before SwiftUI next updates the view (its last edit committed, not yet handed back as a new
    /// generation) keeps undo too: the view showed what the save wrote.
    @Test
    func aReadBackRightAfterAnEditKeepsUndo() throws {
        let file = RereadFile("<div>\nhi\n</div>\n\nAfter.\n")
        let (window, list) = try Self.host(file)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        let view = try #require(window.firstResponder as? TextBlockView)
        view.insertText("#", replacementRange: view.selectedRange())
        #expect(file.save())
        Self.settle(window)
        #expect(file.controller.undoManager.canUndo)
        file.controller.undoManager.undo()
        #expect(file.text(0) == "<div>\nhi\n</div>")
    }

    /// A reload and a save reading back the reloaded document, landing before the view next updates, are another
    /// document too: the history was made against the one before the reload.
    @Test
    func aReloadThenAReadBackStillForgetUndo() throws {
        let file = RereadFile("Intro.\n\nAfter.\n")
        let (window, list) = try Self.host(file)
        defer { window.close() }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        Self.type("x", in: window)
        #expect(file.controller.undoManager.canUndo)
        file.document = MarkdownParser.parse(SourceBuffer("<div>\nhi\n</div>\n"))
        file.generation += 2
        file.reread = file.generation
        Self.settle(window)
        #expect(!file.controller.undoManager.canUndo)
    }

    /// The controller showing the document of a commit it found refused (`show`), as when a save read the file back
    /// just before a keystroke, keeps undo only for a re-read of the generation it showed.
    @Test(arguments: [true, false])
    func showingAReadBackKeepsUndo(rereads: Bool) {
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        editing.controller.documentGeneration = 1
        editing.place(0, 0)
        editing.type("x")
        #expect(editing.controller.undoManager.canUndo)
        editing.controller.show(MarkdownParser.parse(SourceBuffer("xIntro.\n\nAfter.\n")), generation: 2, reread: rereads ? 2 : nil)
        #expect(editing.controller.undoManager.canUndo == rereads)
    }

    private static func host(_ file: RereadFile) throws -> (NSWindow, BlockListView) {
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RereadFileView(file: file))
        settle(window)
        let host = try #require(window.contentView)
        return (window, try #require(listView(inside: host)))
    }

    private static func settle(_ window: NSWindow) {
        for _ in 0..<2 {
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    private static func listView(inside view: NSView) -> BlockListView? {
        (view as? BlockListView) ?? view.subviews.lazy.compactMap(listView(inside:)).first
    }

    private static func type(_ text: String, in window: NSWindow) {
        let view = window.firstResponder as? TextBlockView
        view?.insertText(text, replacementRange: view?.selectedRange() ?? NSRange(location: 0, length: 0))
        settle(window)
    }

    /// The view shows the file's blocks: one item each, the mounted ones as the renderer shows their leaves.
    private static func expectShows(_ file: RereadFile, in list: BlockListView, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(list.engine.document?.leaves.isIdentical(to: file.document.leaves) == true, sourceLocation: sourceLocation)
        #expect(list.engine.index.leafCount == file.document.leaves.count, sourceLocation: sourceLocation)
        #expect(!list.engine.mounted.isEmpty, sourceLocation: sourceLocation)
        for (item, block) in list.engine.mounted {
            let leafIndex = list.engine.index.leaf(ofItem: item)
            let leaf = file.document.leaves[leafIndex]
            let rendered = BlockRenderer.render(
                leaf, segment: 0, segments: 1, in: file.document, theme: list.theme, revealsSource: leaf.id == list.engine.revealedBlock
            )
            #expect(block.view.textBlock.string == rendered.text.string, "leaf \(leafIndex)", sourceLocation: sourceLocation)
        }
    }
}

/// A file's document as the app's session keeps it, edited through the view's commits; a save that reads back as other
/// blocks makes a new generation, which it marks as a re-read unless `marksRereads` is off (a reload).
@MainActor
@Observable
private final class RereadFile {
    var document: MarkdownDocument
    var generation = 1
    var reread: Int?
    @ObservationIgnored var marksRereads = true
    @ObservationIgnored let controller = EditorController()

    init(_ markdown: String) {
        document = MarkdownParser.parse(SourceBuffer(markdown))
        controller.commit = { [unowned self] change, _ in
            guard controller.documentGeneration == generation else {
                return nil
            }
            change(&document)
            generation += 1
            controller.documentGeneration = generation
            return document
        }
    }

    func text(_ leaf: Int) -> String {
        PlainTextProjection.text(of: document.content(at: leaf))
    }

    /// Saves as `DocumentSession` does, returning whether the file read back as other blocks.
    func save() -> Bool {
        let saved = MarkdownSerializer.serialize(document)
        document = saved.document
        if saved.isReparsed {
            generation += 1
            reread = marksRereads ? generation : nil
        }
        return saved.isReparsed
    }
}

private struct RereadFileView: View {
    let file: RereadFile

    var body: some View {
        MarkdownEditorView(RenderedEditorInputs(
            document: file.document,
            generation: file.generation,
            theme: EditorTheme(textSize: 14, accent: EditorWindowTests.accent),
            isEditable: true,
            allowsWritingTools: true,
            rereadGeneration: file.reread,
            controller: file.controller
        ))
    }
}
