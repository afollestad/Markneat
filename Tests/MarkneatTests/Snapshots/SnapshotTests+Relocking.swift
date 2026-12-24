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
        let (canvas, ended) = AsyncStream.makeStream(of: Void.self)
        app.system.drawsSketch = SketchFile(png: Data([1, 2, 3]), size: CGSize(width: 40, height: 20))
        app.system.whileSketching = { for await _ in canvas {} }
        app.system.onFinishSketch = { ended.finish() }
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
        try await waitUntil { !app.system.sketchRequests.isEmpty }
        let key = app.services.notes.key
        await app.services.notes.relock()
        #expect(document.session?.phase == .locked)
        #expect(try sealedText(of: url, with: key)?.contains(".png") == true)
        await hosted.window.deactivate()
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
