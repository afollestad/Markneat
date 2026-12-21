import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Sketches drawn on the app's canvas (`EditorController.drawSketch`), inserted and edited again.
extension EditorWindowTests {
    @Test
    func aDrawnSketchGoesInSizedToItsCanvasAsOneStep() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Intro.\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 320, height: 120))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: 6))

        #expect(editing.list.engine.canInsertBlock(.sketch))
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { edits.count == 1 }
        #expect(canvas.opened.count == 1 && canvas.opened[0].editing == nil)
        let width = try #require(canvas.opened.first?.width)
        #expect(width > 100 && width <= EditorMetrics.readableColumnWidth)
        #expect(editing.markdown == "Intro.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n")
        #expect(!MarkdownSerializer.serialize(editing.document).isReparsed)
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        let undoManager = editing.controller.undoManager
        #expect(undoManager.undoActionName == "Insert Sketch")
        undoManager.undo()
        #expect(editing.markdown == "Intro.\n\nAfter.\n")

        // Cancelled, the canvas leaves nothing behind: the next sketch is the only one that goes in.
        canvas.answer = nil
        editing.place(0, 6)
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { canvas.returned == 2 }
        canvas.answer = try Self.sketch(width: 40, height: 20)
        let undone = edits.count
        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { edits.count == undone + 1 }
        #expect(editing.markdown == "Intro.<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"40\" height=\"20\">\n\nAfter.\n")
        let assets = try FileManager.default.contentsOfDirectory(atPath: folder.url.appendingPathComponent("assets").path)
        #expect(assets.sorted() == ["sketch-2.png", "sketch.png"])
    }

    @Test(arguments: [
        ("- a\n- b\n- c\n", 1, "- a\n- <img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n- c\n"),
        ("- b\n  - child\n", 0, "- <img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\"\n  height=\"120\">\n  - child\n"),
        ("- [ ] b\n", 0, "- [ ] ![Sketch](assets/sketch.png)\n")
    ])
    func aSketchInAListItemKeepsTheList(markdown: String, leaf: Int, inserted: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 320, height: 120))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        editing.list.engine.select(anchor: DocumentPosition(index: leaf, offset: 0), focus: DocumentPosition(index: leaf, offset: 1))

        editing.list.engine.insertBlock(.sketch)
        try await waitUntil { edits.count == 1 }
        #expect(editing.markdown == inserted)
        let saved = MarkdownSerializer.serialize(editing.document)
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
    }

    @Test
    func anEditedSketchPointsItsImageAtANewFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let assets = folder.url.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let original = try Self.sketch(width: 320, height: 120)
        try original.png.write(to: assets.appendingPathComponent("sketch.png"))
        let tag = "<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">"
        let editing = Editing("Intro.\n\n\(tag)\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 300, height: 200))
        let edits = SketchEdits()
        var reload: String?
        editing.controller.drawSketch = { sketch, width in
            if let markdown = reload {
                editing.list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)).adoptingIdentities(from: editing.document))
            }
            return await canvas.draw(sketch, width)
        }
        editing.controller.onEdit = { edits.count += 1 }
        let target = ImageResizeTarget(
            rect: .zero, leaf: 1, block: editing.document.leaves[1].id, offset: 0, htmlImage: 0, source: "assets/sketch.png", maxWidth: 400
        )

        reload = "New.\n\nIntro.\n\n\(tag)\n"
        editing.list.engine.editSketch(target)
        try await waitUntil { edits.count == 1 }
        #expect(canvas.opened.first?.editing == original)
        #expect(canvas.opened.first?.width == 320)
        #expect(editing.markdown == "New.\n\nIntro.\n\n<img src=\"assets/sketch-2.png\" alt=\"Sketch\" width=\"300\" height=\"200\">\n")
        let undoManager = editing.controller.undoManager
        #expect(undoManager.undoActionName == "Edit Sketch")
        undoManager.undo()
        #expect(editing.markdown == "New.\n\nIntro.\n\n\(tag)\n")
        #expect(FileManager.default.fileExists(atPath: assets.appendingPathComponent("sketch-2.png").path))

        reload = "Intro.\n"
        editing.place(1, 6)
        let undone = edits.count
        let moved = ImageResizeTarget(
            rect: .zero, leaf: 2, block: editing.document.leaves[2].id, offset: 0, htmlImage: 0, source: "assets/sketch.png", maxWidth: 400
        )
        editing.list.engine.editSketch(moved)
        try await waitUntil { edits.count == undone + 1 }
        #expect(editing.markdown == "Intro.<img src=\"assets/sketch-3.png\" alt=\"Sketch\" width=\"300\" height=\"200\">\n")
        #expect(undoManager.undoActionName == "Insert Sketch")
    }

    @Test
    func aSketchGoesOnlyWhereItCanBeSized() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("Intro.\n\n| a |\n| - |\n| b |\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.controller.drawSketch = { _, _ in nil }
        #expect(!editing.list.engine.canInsertBlock(.sketch))
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        #expect(editing.list.engine.canInsertBlock(.sketch))
        editing.controller.drawSketch = nil
        #expect(!editing.list.engine.canInsertBlock(.sketch))
        editing.controller.drawSketch = { _, _ in nil }
        editing.place(3, 1)
        #expect(editing.list.engine.takesImages)
        #expect(!editing.list.engine.canInsertBlock(.sketch))
        editing.place(0, 6)
        editing.list.isEditable = false
        #expect(!editing.list.engine.canInsertBlock(.sketch))
    }

    @Test
    func sourceInsertsASketchSized() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let controller = SourceEditorController()
        let changes = TextChanges()
        let canvas = try SketchCanvas(answer: Self.sketch(width: 320, height: 120))
        controller.drawSketch = { await canvas.draw($0, $1) }
        controller.onTextChange = { changes.count += 1 }
        controller.load("Before.\n\n")
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        let view = try #require(controller.textView)
        let sketch = Self.item(EditorCommandTag.of(InsertCommand.sketch), action: #selector(MarkdownFormattingActions.insertBlock(_:)))
        view.setSelectedRange(NSRange(location: 9, length: 0))
        #expect(view.validateUserInterfaceItem(sketch))
        view.insertBlock(sketch)
        try await waitUntil { changes.count == 1 }
        #expect(canvas.opened.first?.width == EditorMetrics.readableColumnWidth)
        #expect(view.string == "Before.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">")
        #expect(view.undoManager?.undoActionName == "Insert Sketch")
        controller.drawSketch = nil
        #expect(!view.validateUserInterfaceItem(sketch))
    }

    /// A sketch's file as the canvas gives it back: a PNG at twice its canvas's size, strokes and all.
    static func sketch(width: Int, height: Int) throws -> SketchFile {
        let size = CGSize(width: width, height: height)
        let payload = SketchChunk.Payload(canvasSize: size, drawing: Data([1, 2, 3]))
        let png = try #require(SketchChunk.embedding(payload, in: png(width: width * 2, height: height * 2)))
        return SketchFile(png: png, size: size)
    }
}

/// The app's canvas, answering at once with `answer`.
@MainActor
@Observable
private final class SketchCanvas {
    var answer: SketchFile?
    private(set) var opened: [(editing: SketchFile?, width: CGFloat)] = []
    private(set) var returned = 0

    init(answer: SketchFile?) {
        self.answer = answer
    }

    func draw(_ editing: SketchFile?, _ width: CGFloat) async -> SketchFile? {
        opened.append((editing, width))
        returned += 1
        return answer
    }
}

@MainActor
@Observable
private final class SketchEdits {
    var count = 0
}
