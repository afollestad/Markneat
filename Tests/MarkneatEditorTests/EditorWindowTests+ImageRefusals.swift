import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images and sketches that don't go in, told to the app once (`EditorController.onImagesRefused`), as iOS has no beep.
extension EditorWindowTests {
    @Test(arguments: [false, true])
    func imagesThatCannotBeCopiedAreReportedOnceTheirProgressEnds(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let shots = try ["a.png", "b.png"].map { name in
            let shot = elsewhere.url.appendingPathComponent(name)
            try Self.png(width: 4, height: 4).write(to: shot)
            return ImageImport.file(shot)
        }
        // Where their folder would go.
        _ = try folder.write("Notes", to: "assets")
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }

        #expect(await editors.insert(shots)?.value == false)
        #expect(editors.refused == [2])
        #expect(editors.finishedWhenRefused == [true])
    }

    @Test(arguments: [false, true])
    func imagesThatGoInAreNotReported(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }

        #expect(await editors.insert([.file(shot)])?.value == true)
        #expect(editors.refused.isEmpty)
    }

    /// The view stops taking edits as they're copied.
    @Test(arguments: [false, true])
    func imagesThatCannotLandAreReported(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        let task = try #require(editors.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editors.isEditable = false
        hold.letGo()
        #expect(await task.value == false)
        #expect(editors.refused == [1])
        #expect(editors.finishedWhenRefused == [true])
    }

    @Test(arguments: [false, true])
    func imagesStoppedAreNotReported(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        let task = try #require(editors.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editors.started.first?.cancel()
        #expect(await task.value == false)
        #expect(editors.refused.isEmpty)
    }

    @Test(arguments: [false, true])
    func chosenImagesAreReportedWhenTheyCannotGoIn(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        try Self.png(width: 4, height: 4).write(to: shot)
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }
        /// The folder of copies iOS hands over with what's picked, which nothing may leave behind.
        func copies() throws -> URL {
            let copies = folder.url.appendingPathComponent("copies")
            try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: false)
            return copies
        }

        editors.choose()
        try await waitUntil { editors.panel.isOpen }
        // Cancelled.
        editors.panel.answer([])
        try await waitUntil { editors.panel.answered == 1 }
        editors.choose()
        try await waitUntil { editors.panel.isOpen }
        editors.panel.answer([], failed: 3)
        try await waitUntil { editors.panel.answered == 2 }
        #expect(editors.refused == [3])

        editors.choose()
        try await waitUntil { editors.panel.isOpen }
        editors.isEditable = false
        editors.panel.answer([shot], copies: try copies())
        try await waitUntil { editors.panel.answered == 3 }
        #expect(editors.refused == [3, 1])
        editors.isEditable = true

        editors.choose()
        try await waitUntil { editors.panel.isOpen }
        editors.detach()
        editors.panel.answer([shot], copies: try copies())
        try await waitUntil { editors.panel.answered == 4 }
        #expect(editors.refused == [3, 1, 1])
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("copies").path))
    }

    @Test(arguments: [false, true])
    func aSketchDrawnForAFileNoLongerShownIsReported(inSource: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editors = try ImageEditors(folder: folder.url, inSource: inSource)
        defer { editors.close() }
        let canvas = try SketchCanvas(answer: Self.sketch(width: 40, height: 20))
        editors.rendered.controller.drawSketch = { await canvas.draw($0, $1) }
        editors.source.drawSketch = { await canvas.draw($0, $1) }

        canvas.holds = true
        editors.drawSketch()
        try await waitUntil { canvas.opened.count == 1 }
        editors.detach()
        canvas.release()
        await editors.sketching?.value
        #expect(editors.refused == [1])
    }

    /// Its file deleted, or replaced by a plain image, since it was shown.
    @Test(arguments: [false, true])
    func aSketchWithNothingToEditIsSaid(isReplaced: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        if isReplaced {
            try Self.png(width: 120, height: 80).write(to: folder.url.appendingPathComponent("sketch.png"))
        }
        let editing = Editing("![s](sketch.png)\n")
        defer { editing.close() }
        let (controller, engine) = (editing.controller, editing.list.engine)
        engine.setImageSource(directory: folder.url, allowsRemote: false)
        let canvas = SketchCanvas(answer: nil)
        controller.drawSketch = { await canvas.draw($0, $1) }
        var refusals = 0
        controller.onSketchRefused = { refusals += 1 }

        for _ in 0..<2 {
            engine.editSketch(ImageResizeTarget(
                rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: nil, source: "sketch.png", maxWidth: 400
            ))
            await controller.readingSketch?.value
            await controller.sketching?.value
        }
        #expect(refusals == 2)
        #expect(canvas.opened.isEmpty)
    }

    enum EditedSketchEnd: CaseIterable {
        case viewGone, fileMoved, notCopied, viewGoneAsItCopied, imageGoneWithNoCaret
    }

    @Test(arguments: EditedSketchEnd.allCases)
    func anEditedSketchThatCannotGoInIsReportedOnce(end: EditedSketchEnd) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try Self.sketch(width: 120, height: 80).png.write(to: folder.url.appendingPathComponent("sketch.png"))
        let markdown = "<img src=\"sketch.png\" alt=\"Sketch\" width=\"120\" height=\"80\">\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        let (controller, engine) = (editing.controller, editing.list.engine)
        engine.setImageSource(directory: folder.url, allowsRemote: false)
        var refused: [Int] = []
        controller.onImagesRefused = { refused.append($0) }
        let canvas = try SketchCanvas(answer: Self.sketch(width: 300, height: 200))
        controller.drawSketch = { await canvas.draw($0, $1) }

        canvas.holds = true
        engine.editSketch(ImageResizeTarget(
            rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: 0, source: "sketch.png", maxWidth: 400
        ))
        try await waitUntil { canvas.opened.count == 1 }
        switch end {
        case .viewGone:
            controller.detach(engine)
        case .fileMoved:
            engine.setImageSource(directory: elsewhere.url, allowsRemote: false)
        case .notCopied:
            _ = try folder.write("Notes", to: "assets")
        case .viewGoneAsItCopied:
            // Asked as the copy starts.
            controller.assetClaim = { [weak controller, weak engine] in
                engine.map { controller?.detach($0) }
                return nil
            }
        case .imageGoneWithNoCaret:
            editing.list.setDocument(MarkdownParser.parse(SourceBuffer("```\ncode\n```\n")), keepingPlace: false)
        }
        canvas.release()
        await controller.sketching?.value
        #expect(refused == [1])
    }
}

/// A file open in both views, for images to be put in with the one `inSource` picks, recording what the app is told.
@MainActor
private final class ImageEditors {
    let rendered = EditorWindowTests.Editing("Before after.\n")
    let source = SourceEditorController()
    let panel = ImagePanel()
    private(set) var refused: [Int] = []
    /// Whether every import had ended at each of `refused`.
    private(set) var finishedWhenRefused: [Bool] = []
    private(set) var started: [ImageImportProgress] = []
    private let inSource: Bool
    private let window: NSWindow
    private let view: SourceTextView

    init(folder: URL, inSource: Bool) throws {
        self.inSource = inSource
        source.load("Before after.\n")
        window = EditorWindowTests.host(source, imageDirectory: folder)
        view = try #require(source.textView)
        rendered.list.engine.setImageSource(directory: folder, allowsRemote: false)
        // What follows the panel's answer follows straight on.
        let choose = { [panel] in
            let chosen = await panel.choose()
            panel.answered += 1
            return chosen
        }
        let onImagesRefused: (Int) -> Void = { [weak self] count in
            guard let self else {
                return
            }
            refused.append(count)
            finishedWhenRefused.append(started.allSatisfy(\.isFinished))
        }
        let onImportingImages: (ImageImportProgress) -> Void = { [weak self] in self?.started.append($0) }
        rendered.controller.chooseImages = choose
        rendered.controller.onImagesRefused = onImagesRefused
        rendered.controller.onImportingImages = onImportingImages
        source.chooseImages = choose
        source.onImagesRefused = onImagesRefused
        source.onImportingImages = onImportingImages
    }

    var isEditable = true {
        didSet {
            rendered.list.engine.isEditable = isEditable
            view.isEditable = isEditable
        }
    }

    var sketching: Task<Void, Never>? {
        inSource ? source.sketching : rendered.controller.sketching
    }

    func insert(_ images: [ImageImport]) -> Task<Bool, Never>? {
        guard !inSource else {
            return view.insertImages(images)
        }
        rendered.place(0, 7)
        return rendered.list.engine.insert(images)
    }

    func choose() {
        if inSource {
            view.chooseImagesToInsert()
        } else {
            rendered.place(0, 7)
            rendered.list.engine.chooseImagesToInsert()
        }
    }

    func drawSketch() {
        if inSource {
            view.drawSketchToInsert()
        } else {
            rendered.place(0, 7)
            rendered.list.engine.drawSketchToInsert()
        }
    }

    func detach() {
        source.detach(view)
        rendered.controller.detach(rendered.list.engine)
    }

    func close() {
        window.close()
        rendered.close()
    }
}
