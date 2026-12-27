import AppKit
import Foundation
@testable import MarkneatEditor
@testable import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Input under way in a locked note's window as the notes relock.
extension SnapshotTests {
    @MainActor
    private func lock(_ document: OpenDocument, in hosted: HostedWorkspace) async throws -> URL {
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        try await hosted.app.services.notes.setPassword("one", hint: nil)
        try await hosted.app.services.notes.lock(session.url, in: hosted.notes)
        return session.url
    }

    /// The canvas ends as by its Done, and the sketch lands before the note locks.
    @Test(arguments: [false, true])
    @MainActor
    func aSketchBeingDrawnLandsBeforeTheNoteLocks(sourceMode: Bool) async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n"], open: "Note.md")
        defer { hosted.close() }
        let app = hosted.app
        let document = try #require(hosted.window.document)
        let url = try await lock(document, in: hosted)
        try await beginSketch(in: hosted, sourceMode: sourceMode)
        let key = app.services.notes.key
        await app.services.notes.relock()
        #expect(document.session?.phase == .locked)
        #expect(try sealedText(of: url, with: key)?.contains(".png") == true)
        await hosted.window.deactivate()
    }

    @Test(arguments: [false, true])
    @MainActor
    func aSketchBeingDrawnLandsInItsNoteAsAnotherOpens(sourceMode: Bool) async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n", "Other.md": "Two.\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        let url = try #require(document.session?.url)
        try await beginSketch(in: hosted, sourceMode: sourceMode)
        await hosted.window.open("Other.md")
        #expect(hosted.window.openFile == "Other.md")
        #expect(try String(contentsOf: url, encoding: .utf8).contains(".png"))
        #expect(try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent("Other.md"), encoding: .utf8) == "Two.\n")
        await hosted.window.deactivate()
    }

    /// As one still downloading.
    @Test
    @MainActor
    func aSketchStillBeingReadToEditOpensNoCanvasAsAnotherNoteOpens() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "<img src=\"sketch.png\">\n", "Other.md": "Two.\n"], open: "Note.md")
        defer { hosted.close() }
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 40, height: 20), drawing: Data([1, 2, 3]))
        let png = try #require(SketchChunk.embedding(payload, in: Self.scribble(width: 80, height: 40)))
        try png.write(to: hosted.notes.appendingPathComponent("sketch.png"))
        let controller = try #require(hosted.window.document?.renderedEditor)
        let gate = DispatchSemaphore(value: 0)
        let reads = (0..<ImageReads.maxReadsAtOnce).map { _ in Task { await ImageReads.onReads { _ = gate.wait(timeout: .now() + 60) } } }

        do {
            // Let go before its note closes: the view it reads, unowned, goes then.
            let engine = try await hosted.list().engine
            let block = try #require(engine.document?.leaves.first?.id)
            engine.editSketch(ImageResizeTarget(
                rect: .zero, leaf: 0, block: block, offset: 0, htmlImage: 0, source: "sketch.png", maxWidth: 400
            ))
        }
        let reading = try #require(controller.readingSketch)
        let opening = Task { await hosted.window.open("Other.md") }
        try await waitUntil { hosted.window.openFile == "Other.md" }
        reads.forEach { _ in gate.signal() }
        await reading.value
        await opening.value
        #expect(controller.sketching == nil)
        #expect(hosted.app.system.sketchRequests.isEmpty)
        await hosted.window.deactivate()
    }

    @Test
    @MainActor
    func aSketchDrawnBehindASlowImageLandsInItsNoteAsAnotherOpens() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n", "Other.md": "Two.\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        let url = try #require(document.session?.url)
        let slow = ImageImportProgress(count: 1)
        document.renderedEditor.onImportingImages?(slow)
        document.renderedEditor.imageImport = Task {
            while !slow.copy.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
            }
            slow.finish()
            return false
        }
        try await beginSketch(in: hosted, sourceMode: false)
        await hosted.window.open("Other.md")
        #expect(hosted.window.openFile == "Other.md")
        #expect(try String(contentsOf: url, encoding: .utf8).contains(".png"))
        await hosted.window.deactivate()
    }

    /// Opens the canvas from the note's editor and leaves it open until the app ends it, with something drawn.
    private func beginSketch(in hosted: HostedWorkspace, sourceMode: Bool) async throws {
        let (system, document) = (hosted.app.system, try #require(hosted.window.document))
        let (canvas, ended) = AsyncStream.makeStream(of: Void.self)
        system.drawsSketch = SketchFile(png: Data([1, 2, 3]), size: CGSize(width: 40, height: 20))
        system.whileSketching = { for await _ in canvas {} }
        system.onFinishSketch = { ended.finish() }
        if sourceMode {
            await hosted.window.toggleSource()
            #expect(await hosted.settle { document.isTextLoaded && document.editor.host?.canDrawSketch == true })
            document.editor.select(0)
            document.editor.host?.drawSketchToInsert()
        } else {
            let list = try await hosted.list()
            list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
            list.engine.drawSketchToInsert()
        }
        try await waitUntil { !system.sketchRequests.isEmpty }
    }

    /// What keeps the images' place holds the note's text.
    @Test
    @MainActor
    func imagesBeingChosenAsTheNoteLocksDoNotGoIn() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n"], open: "Note.md")
        defer { hosted.close() }
        let copies = try TemporaryFolder()
        defer { copies.cleanUp() }
        let notes = hosted.app.services.notes
        let document = try #require(hosted.window.document)
        let url = try await lock(document, in: hosted)
        let list = try await hosted.list()
        let (panel, answered) = AsyncStream.makeStream(of: Void.self)
        document.renderedEditor.chooseImages = {
            for await _ in panel {}
            return ChosenImages(files: [copies.url.appendingPathComponent("shot.png")], copies: copies.url)
        }
        var refused: [Int] = []
        document.renderedEditor.onImagesRefused = { refused.append($0) }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        list.engine.insertBlock(.image)
        #expect(document.renderedEditor.imagePlace != nil)

        let key = notes.key
        await notes.relock()
        #expect(document.session?.phase == .locked)
        #expect(await hosted.settle { document.renderedEditor.imagePlace == nil })
        answered.finish()
        #expect(await hosted.settle { refused == [1] })
        #expect(!FileManager.default.fileExists(atPath: copies.url.path))
        #expect(try sealedText(of: url, with: key) == "One.\n")
        await hosted.window.deactivate()
    }

    @Test
    @MainActor
    func aTagBeingTypedLandsBeforeTheNoteLocks() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n"], open: "Note.md")
        defer { hosted.close() }
        let notes = hosted.app.services.notes
        let document = try #require(hosted.window.document)
        let url = try await lock(document, in: hosted)
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        list.engine.insertBlock(.tags)
        let field = try #require((list.engine.frontMatterHeader?.host as? FrontMatterHeaderHost)?.field(for: .newTag))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("beach", replacementRange: editor.selectedRange())

        let key = notes.key
        await notes.relock()
        #expect(document.session?.phase == .locked)
        #expect(try sealedText(of: url, with: key)?.contains("tags: [beach]") == true)
        await hosted.window.deactivate()
    }

    private func sealedText(of url: URL, with key: NoteKey?) throws -> String? {
        String(bytes: try LockedNoteEnvelope.open(Data(contentsOf: url), with: #require(key)), encoding: .utf8)
    }
}
