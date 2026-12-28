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
        #expect(canvas.opened.first?.editing?.png == original.png)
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
        #expect(view.sourceTextWidth > 0 && view.sourceTextWidth < EditorMetrics.readableColumnWidth)
        #expect(canvas.opened.first?.width == view.sourceTextWidth)
        #expect(view.string == "Before.\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">")
        #expect(view.undoManager?.undoActionName == "Insert Sketch")
        controller.drawSketch = nil
        #expect(!view.validateUserInterfaceItem(sketch))
    }

    @Test
    func aSketchShowsABadgeThatReopensIt() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("![s](s.png)\n\nAfter.\n")
        defer { editing.close() }
        let sketch = try Self.sketch(width: 120, height: 80)
        let canvas = SketchCanvas(answer: nil)
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        _ = try Self.loadImage(in: editing, folder: folder.url, named: "s.png", data: sketch.png)
        let center = try Self.imageCenter(in: editing)

        editing.list.engine.updateImageTarget(at: center)
        let overlay = try #require(editing.list.imageOverlay)
        let badge = try #require(overlay.target?.badgeRect)
        let onBadge = NSPoint(x: badge.midX, y: badge.midY)
        editing.window.makeFirstResponder(nil)
        func press(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: editing.list.canvas.convert(onBadge, to: nil), modifierFlags: flags, timestamp: 0,
                windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        for menuClick in [try Self.rightClick(at: onBadge, editing), try press(.control)] {
            overlay.currentEvent = { menuClick }
            #expect(overlay.hitTest(onBadge) == nil)
        }
        let plain = try press([])
        overlay.currentEvent = { plain }
        #expect(overlay.hitTest(onBadge) === overlay)
        overlay.mouseDown(with: plain)
        try await waitUntil { canvas.returned == 1 }
        var opened = sketch
        opened.source = canvas.opened.first?.editing?.source
        #expect(opened.source != nil && canvas.opened.first?.editing == opened)
        #expect(editing.list.engine.documentHasKeyboard)

        // No badge without the app's canvas, nor in a note that can't change.
        editing.controller.drawSketch = nil
        editing.list.engine.updateImageTarget(at: center)
        #expect(overlay.target != nil && overlay.target?.badgeRect == nil)
        #expect(overlay.hitTest(onBadge) == nil)
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.list.isEditable = false
        editing.list.engine.updateImageTarget(at: center)
        #expect(overlay.target == nil)

        var small = ImageResizeTarget(
            rect: CGRect(x: 0, y: 0, width: 40, height: 30), leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: nil,
            source: "s.png", maxWidth: 400
        )
        small.isSketch = true
        #expect(small.badgeRect == nil)
    }

    @Test
    func aPlainImageHasNoBadge() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("![s](s.png)\n")
        defer { editing.close() }
        editing.controller.drawSketch = { _, _ in nil }
        _ = try Self.loadImage(in: editing, folder: folder.url, named: "s.png")
        editing.list.engine.updateImageTarget(at: try Self.imageCenter(in: editing))
        #expect(editing.list.imageOverlay?.target != nil)
        #expect(editing.list.imageOverlay?.target?.badgeRect == nil)
        #expect(editing.list.editSketchItem(for: try Self.rightClick(at: Self.imageCenter(in: editing), editing)) == nil)
    }

    @Test
    func aSecondPressWhileASketchIsOpenIsIgnored() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let assets = folder.url.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let first = try Self.sketch(width: 120, height: 80)
        let second = try Self.sketch(width: 100, height: 60)
        try first.png.write(to: assets.appendingPathComponent("a.png"))
        try second.png.write(to: assets.appendingPathComponent("b.png"))
        let editing = Editing("![a](assets/a.png)\n\n![b](assets/b.png)\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = SketchCanvas(answer: nil)
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        func target(_ leaf: Int, _ source: String) -> ImageResizeTarget {
            ImageResizeTarget(rect: .zero, leaf: leaf, block: editing.document.leaves[leaf].id, offset: 0, htmlImage: nil,
                              source: source, maxWidth: 400)
        }

        canvas.holds = true
        editing.list.engine.editSketch(target(0, "assets/a.png"))
        editing.list.engine.editSketch(target(0, "assets/a.png"))
        try await waitUntil { canvas.opened.count == 1 }
        canvas.release()
        try await waitUntil { canvas.returned == 1 }
        editing.list.engine.editSketch(target(1, "assets/b.png"))
        try await waitUntil { canvas.opened.count == 2 }
        #expect(canvas.opened[1].editing?.png == second.png)
    }

    /// Both the block's menu and, with the block selected, the canvas's.
    @Test
    func aRightClickOnASketchOffersEditSketch() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("![s](s.png)\n\nAfter.\n")
        defer { editing.close() }
        let sketch = try Self.sketch(width: 120, height: 80)
        let canvas = SketchCanvas(answer: nil)
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        _ = try Self.loadImage(in: editing, folder: folder.url, named: "s.png", data: sketch.png)
        let click = try Self.rightClick(at: Self.imageCenter(in: editing), editing)
        let view = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }?.view.textBlock)

        let item = try #require(view.menu(for: click)?.items.first { $0.title == "Edit Sketch…" })
        #expect(view.validateUserInterfaceItem(item))
        view.editSketch(item)
        try await waitUntil { canvas.returned == 1 }
        #expect(canvas.opened.first?.editing?.png == sketch.png)
        let after = try #require(editing.list.engine.mounted.values.first { $0.leaf == 1 }?.view.textBlock)
        let plain = try #require(after.menu(for: try Self.rightClick(at: Self.center(of: after, in: editing), editing)))
        #expect(!plain.items.contains { $0.title == "Edit Sketch…" })

        editing.list.engine.blockSelection = BlockSelection(anchor: 0, focus: 0)
        let selected = try #require(editing.list.canvas.menu(for: click)?.items.first { $0.title == "Edit Sketch…" })
        #expect(editing.list.canvas.validateUserInterfaceItem(selected))
        editing.list.isEditable = false
        #expect(!editing.list.canvas.validateUserInterfaceItem(selected))
    }

    /// One action per sketch in the caret's block, or in the one block selected.
    @Test
    func voiceOverOffersEditSketch() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing("See ![s](s.png) and ![t](s.png).\n\nAfter.\n")
        defer { editing.close() }
        let sketch = try Self.sketch(width: 120, height: 80)
        let canvas = SketchCanvas(answer: nil)
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        _ = try Self.loadImage(in: editing, folder: folder.url, named: "s.png", data: sketch.png)

        editing.place(0, 2)
        let action = try #require(editing.list.engine.caretActions().first { $0.name == "Edit Sketch 1" })
        #expect(action.perform())
        try await waitUntil { canvas.returned == 1 }
        #expect(canvas.opened.first?.editing?.png == sketch.png)
        editing.place(1, 2)
        #expect(!editing.list.engine.caretActions().contains { $0.name.hasPrefix("Edit Sketch") })
        editing.window.makeFirstResponder(editing.list.canvas)
        editing.list.engine.blockSelection = BlockSelection(anchor: 0, focus: 0)
        #expect(editing.list.engine.caretActions().map(\.name) == ["Edit Sketch 1", "Edit Sketch 2"])
        editing.list.isEditable = false
        #expect(editing.list.engine.caretActions().isEmpty)
    }

    /// The middle of the first image in leaf 0, in the canvas.
    private static func imageCenter(in editing: Editing) throws -> NSPoint {
        let view = try #require(editing.list.engine.mounted.values.first { $0.leaf == 0 }?.view.textBlock)
        let frame = try #require(view.imageFrame(atCharacter: (view.string as NSString).range(of: "\u{FFFC}").location))
        return view.convert(NSPoint(x: frame.midX, y: frame.midY), to: editing.list.canvas)
    }

    /// Drawn before the app ended, in a list the person hasn't clicked yet.
    @Test(arguments: [
        (nil, "End.\n", "End.<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n"),
        ("gone.png", "End.\n", "End.<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n"),
        ("old.png", "![Old](old.png)\n\nEnd.\n", "<img src=\"assets/sketch.png\" alt=\"Old\" width=\"320\" height=\"120\">\n\nEnd.\n"),
        (nil, "", "<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n"),
        (nil, "Hi.\n\n![Old](old.png)\n", "Hi.\n\n![Old](old.png)\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n"),
        (nil, "```\ncode\n```\n", "```\ncode\n```\n\n<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n")
    ])
    func aSketchKeptFromBeforeGoesWhereItWasMeant(source: String?, markdown: String, expected: String) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = try SketchCanvas(answer: Self.sketch(width: 320, height: 120))
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }
        var draft = try Self.sketch(width: 320, height: 100)
        (draft.source, draft.draft) = (source, UUID())

        editing.controller.resumeSketch(draft)
        try await waitUntil { edits.count > 0 && editing.markdown.contains("assets/sketch.png") }

        #expect(canvas.opened.map(\.editing) == [draft])
        #expect(editing.markdown == expected)
    }

    private static func center(of view: NSView, in editing: Editing) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: editing.list.canvas)
    }

    private static func rightClick(at point: NSPoint, _ editing: Editing) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: editing.list.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// A sketch's file as the canvas gives it back: a PNG at twice its canvas's size, strokes and all.
    static func sketch(width: Int, height: Int) throws -> SketchFile {
        let size = CGSize(width: width, height: height)
        let payload = SketchChunk.Payload(canvasSize: size, drawing: Data([1, 2, 3]))
        let png = try #require(SketchChunk.embedding(payload, in: png(width: width * 2, height: height * 2)))
        return SketchFile(png: png, size: size)
    }
}

/// The app's canvas, answering with `answer`: at once, or while `holds`, once released.
@MainActor
@Observable
final class SketchCanvas {
    var answer: SketchFile?
    var holds = false
    private(set) var opened: [(editing: SketchFile?, width: CGFloat)] = []
    private(set) var returned = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    init(answer: SketchFile?) {
        self.answer = answer
    }

    func draw(_ editing: SketchFile?, _ width: CGFloat) async -> SketchFile? {
        opened.append((editing, width))
        if holds {
            await withCheckedContinuation { held.append($0) }
        }
        returned += 1
        return answer
    }

    func release() {
        holds = false
        held.forEach { $0.resume() }
        held = []
    }
}

@MainActor
@Observable
final class SketchEdits {
    var count = 0
}
