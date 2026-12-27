import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A canvas's sketch going to the view showing its file once the canvas closes, which may not be the one that opened it.
extension EditorWindowTests {
    /// As a list rebuilt for another window size does; anything that held the engine then would crash reading its view.
    @Test
    func aSketchWaitingItsTurnLetsItsViewGo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let canvas = SketchCanvas(answer: try Self.sketch(width: 40, height: 20))
        let asked = SketchEdits()
        let (earlier, download) = AsyncStream<Void>.makeStream()
        weak var engine: BlockListEngine?
        var window: NSWindow?
        let controller = autoreleasepool {
            let editing = Editing("Text.\n")
            editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
            editing.controller.drawSketch = { await canvas.draw($0, $1) }
            editing.controller.onImportingImages = { _ in asked.count += 1 }
            editing.controller.imageImport = Task {
                for await _ in earlier {}
                return false
            }
            editing.place(0, 5)
            editing.list.engine.insertBlock(.sketch)
            engine = editing.list.engine
            window = editing.window
            return editing.controller
        }
        defer { download.finish() }
        try await waitUntil { asked.count == 1 }
        autoreleasepool {
            engine.map(controller.detach)
            window?.close()
            window = nil
        }
        #expect(engine == nil)
    }

    @Test(arguments: [false, true])
    func anEditedSketchGoesToTheListShowingItsFile(builtWhileItCopies: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let assets = folder.url.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try Self.sketch(width: 120, height: 80).png.write(to: assets.appendingPathComponent("sketch.png"))
        let markdown = "<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"120\" height=\"80\">\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let rebuilt = Editing(markdown)
        defer { rebuilt.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        rebuilt.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        // The same document, as the rebuilt list is given.
        rebuilt.list.setDocument(editing.document)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 300, height: 200))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        let target = ImageResizeTarget(
            rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: 0, source: "assets/sketch.png", maxWidth: 400
        )

        canvas.holds = true
        editing.list.engine.editSketch(target)
        try await waitUntil { canvas.opened.count == 1 }
        let rebuild = {
            editing.controller.detach(editing.list.engine)
            editing.controller.attach(rebuilt.list.engine)
        }
        if builtWhileItCopies {
            // Asked as the copy starts.
            editing.controller.assetClaim = {
                rebuild()
                return nil
            }
        } else {
            rebuild()
        }
        canvas.release()
        try await waitUntil { edits.count == 1 }
        #expect(rebuilt.markdown == "<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"300\" height=\"200\">\n")
        #expect(editing.markdown == markdown)
    }

    @Test
    func aNewSketchGoesWhereTheCaretWasInAListBuiltWhileTheCanvasWasOut() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        let rebuilt = Editing("")
        defer { rebuilt.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        rebuilt.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        rebuilt.list.setDocument(editing.document)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 40, height: 20))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        editing.place(1, 0)

        canvas.holds = true
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { canvas.opened.count == 1 }
        editing.controller.detach(editing.list.engine)
        editing.controller.attach(rebuilt.list.engine)
        #expect(rebuilt.list.engine.pasteTarget(in: rebuilt.document) == nil)
        canvas.release()
        try await waitUntil { edits.count == 1 }
        #expect(rebuilt.markdown == "Intro.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"40\" height=\"20\">After.\n")
        #expect(rebuilt.list.engine.documentHasKeyboard)
    }

    /// As on iOS, where the note's text has the keyboard back from the canvas only after the sketch goes in.
    @Test
    func aNewSketchTakesTheSelectionItWasDrawnOverWithTheKeyboardGone() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 40, height: 20))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: 6))

        canvas.holds = true
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { canvas.opened.count == 1 }
        editing.window.makeFirstResponder(nil)
        #expect(editing.list.engine.pasteTarget(in: editing.document) == nil)
        canvas.release()
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == "Intro.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"40\" height=\"20\">\n")
    }

    @Test
    func sourceInsertsASketchInTheViewShowingItsFileOnceTheCanvasCloses() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let controller = SourceEditorController()
        let changes = TextChanges()
        let canvas = try SketchCanvas(answer: Self.sketch(width: 40, height: 20))
        controller.drawSketch = { await canvas.draw($0, $1) }
        controller.onTextChange = { changes.count += 1 }
        controller.load("Before.\n\nAfter.\n")
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 9, length: 0))

        canvas.holds = true
        view.insertBlock(Self.item(EditorCommandTag.of(InsertCommand.sketch), action: #selector(MarkdownFormattingActions.insertBlock(_:))))
        try await waitUntil { canvas.opened.count == 1 }
        controller.detach(view)
        let rebuilt = Self.host(controller, imageDirectory: folder.url)
        defer { rebuilt.close() }
        let shown = try #require(controller.textView)
        #expect(shown !== view)
        canvas.release()
        try await waitUntil { changes.count == 1 }
        #expect(shown.string == "Before.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"40\" height=\"20\">After.\n")
    }

    @Test
    func aNewSketchGoesBesideTextAnInputMethodWasConverting() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 40, height: 20))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        editing.place(1, 0)
        // A clause selected, as an input method converting does.
        let nowhere = NSRange(location: NSNotFound, length: 0)
        editing.focused?.setMarkedText("日本語", selectedRange: NSRange(location: 0, length: 3), replacementRange: nowhere)

        canvas.holds = true
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { canvas.opened.count == 1 }
        editing.window.makeFirstResponder(nil)
        let landed = edits.count
        canvas.release()
        try await waitUntil { edits.count == landed + 1 }
        #expect(editing.markdown == "Intro.\n\n日本語<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"40\" height=\"20\">After.\n")
    }
}
