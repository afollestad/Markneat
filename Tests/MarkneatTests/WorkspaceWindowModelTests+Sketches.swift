import Foundation
import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatUI

extension WorkspaceWindowModelTests {
    @Test
    func bothEditorsDrawSketchesOnTheSystemsCanvas() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let document = try #require(window.document)
        let drawn = SketchFile(png: Data([1, 2, 3]), size: CGSize(width: 40, height: 20))
        app.system.drawsSketch = drawn

        let rendered = try #require(document.renderedEditor.drawSketch)
        #expect(await rendered(nil, 320) == drawn)
        let source = try #require(document.editor.drawSketch)
        #expect(await source(drawn, 40) == drawn)
        #expect(app.system.sketchRequests.map(\.editing) == [nil, drawn])
        #expect(app.system.sketchRequests.map(\.width) == [320, 40])
    }

    @Test
    func aSketchThatCannotOpenIsSaidWhereEditorsDoNotBeep() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.editorsBeep = false
        let window = try await notes(in: app)
        let refused = try #require(window.document?.renderedEditor.onSketchRefused)

        refused()
        try await waitUntil { !app.system.windowNotices.isEmpty }
        #expect(app.system.windowNotices == ["Couldn't Open the Sketch"])
    }

    @Test
    func aSketchOpenInTheBackgroundIsOfferedAsItsNoteOpensNext() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let note = try #require(window.openFileRealPath)
        try await draw(in: window, app) {
            await app.services.lifecycle.enterBackground()
            let kept = app.services.sketchDrafts.draft(of: note)
            #expect(kept.map { [$0.png, Data($0.source?.utf8 ?? "".utf8)] } == [Data([1, 2, 3]), Data("s.png".utf8)])
            #expect(kept?.size == CGSize(width: 40, height: 20))
            app.services.lifecycle.enterForeground()
            app.system.drawsSketch = Self.unfinished
        }

        await window.open("B.md")
        await window.open("A.md")
        try await waitUntil { window.confirmation == .resumeSketch("A.md") }
        // The question goes with its note.
        await window.open("B.md")
        #expect(window.confirmation == nil)
        await window.open("A.md")
        try await waitUntil { window.confirmation == .resumeSketch("A.md") }
        window.discardSketch()
        #expect(app.services.sketchDrafts.draft(of: note) == nil)
    }

    /// iOS can take a window's scene with the app in front, or never have kept its sketch.
    @Test(arguments: [false, true], [false, true])
    func aSketchIsKeptUntilThePersonClosesItsCanvas(isDone: Bool, isInBackground: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let note = try #require(window.openFileRealPath)
        let done = isDone ? SketchFile(png: Data([4]), size: CGSize(width: 40, height: 20)) : nil
        for leaves in [false, true] {
            try await draw(in: window, app) {
                await app.services.lifecycle.enterBackground()
                #expect(app.services.sketchDrafts.draft(of: note) != nil)
                if !isInBackground {
                    app.services.lifecycle.enterForeground()
                }
                app.system.drawsSketch = leaves ? Self.unfinished : done
            }
            #expect((app.services.sketchDrafts.draft(of: note) != nil) == leaves)
        }
    }

    /// Another device's changes, synced meanwhile, before iOS takes the scene.
    @Test(arguments: [false, true])
    func aSketchKeptInTheBackgroundFollowsWhatHappensToItsNote(isLocked: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let note = try #require(window.openFileRealPath)
        let moved = (note as NSString).deletingLastPathComponent + "/Trip.md"
        try await draw(in: window, app) {
            await app.services.lifecycle.enterBackground()
            if isLocked {
                app.services.summaries.noteLocked(at: note)
            } else {
                try? FileManager.default.moveItem(atPath: note, toPath: moved)
                app.services.summaries.fileMoved(from: note, to: moved)
            }
            app.system.drawsSketch = Self.unfinished
        }
        #expect(app.services.sketchDrafts.draft(of: note) == nil)
        #expect((app.services.sketchDrafts.draft(of: moved) != nil) == !isLocked)
    }

    @Test
    func aSecondSketchLeavesTheOneKeptBefore() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let note = try #require(window.openFileRealPath)
        let first = SketchDrafts.Draft(id: UUID(), png: Data([9]), size: CGSize(width: 40, height: 20), source: nil)
        app.services.sketchDrafts.keep(first, of: note)
        try await draw(in: window, app) {
            await app.services.lifecycle.enterBackground()
            app.services.lifecycle.enterForeground()
        }
        #expect(app.services.sketchDrafts.draft(of: note) == first)
    }

    @Test
    func aKeptSketchFollowsItsNoteAndStaysOutOfANewOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let folder = (try #require(window.openFileRealPath) as NSString).deletingLastPathComponent
        let draft = SketchDrafts.Draft(id: UUID(), png: Data([1]), size: CGSize(width: 40, height: 20), source: nil)
        app.services.sketchDrafts.keep(draft, of: folder + "/A.md")
        _ = try await window.rename("A.md", to: "Trip.md")
        #expect(app.services.sketchDrafts.draft(of: folder + "/Trip.md") == draft)
        #expect(app.services.sketchDrafts.draft(of: folder + "/A.md") == nil)

        app.services.sketchDrafts.keep(draft, of: folder + "/Untitled.md")
        await window.newFile()
        try #require(window.openFile == "Untitled.md")
        #expect(app.services.sketchDrafts.draft(of: folder + "/Untitled.md") == nil)

        await window.open("Trip.md")
        await window.moveToTrash("Trip.md")
        _ = try await window.rename("B.md", to: "Trip.md")
        #expect(app.services.sketchDrafts.draft(of: folder + "/Trip.md") == nil)
    }

    @Test
    func aKeptSketchFollowsItsNoteToAnotherWorkspaceAndBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        window.undoManagerOverride = UndoManager()
        let note = try #require(window.openFileRealPath)
        let journal = try app.services.workspaces.create(named: "Journal")
        let there = FileTreeLister.realPath(of: try #require(app.services.workspaces.directory(for: journal.id))) + "/A.md"
        let draft = SketchDrafts.Draft(id: UUID(), png: Data([1]), size: CGSize(width: 40, height: 20), source: nil)
        app.services.sketchDrafts.keep(draft, of: note)

        await window.transfer("A.md", to: .workspace(.internal(journal.id)), copying: false)
        #expect(app.services.sketchDrafts.draft(of: there) == draft)
        window.undoManagerOverride?.undo()
        try await waitUntil { window.openFile == "A.md" }
        #expect(app.services.sketchDrafts.draft(of: note) == draft)
        #expect(app.services.sketchDrafts.draft(of: there) == nil)
    }

    /// iOS shows no question raised under another alert, and the iPhone's list isn't the note.
    @Test(arguments: ["list", "error", "sheet", "question"])
    func aKeptSketchIsOfferedOnceItsNoteIsInSight(cover: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let draft = SketchDrafts.Draft(id: UUID(), png: Data([1]), size: CGSize(width: 40, height: 20), source: nil)
        app.services.sketchDrafts.keep(draft, of: try #require(window.openFileRealPath))
        await window.open("B.md")
        switch cover {
        case "list": window.hidesEditor = true
        case "error": window.show(WorkspaceError("Oops", message: "No."))
        case "sheet": window.sheet = .newICloudWorkspace
        default: break
        }
        await window.open("A.md")
        if cover == "question" {
            window.confirmation = .resumeSketch("Other.md")
        }
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        for _ in 0..<200 {
            await Task.yield()
        }
        #expect(window.confirmation != .resumeSketch("A.md"))

        _ = try await window.rename("A.md", to: "Trip.md")
        // The file's own notice of the move, which the window looks for its sketches by, can take a moment.
        try await waitUntil { session.url.lastPathComponent == "Trip.md" }
        (window.hidesEditor, window.error, window.sheet, window.confirmation) = (false, nil, nil, nil)
        try await waitUntil { window.confirmation == .resumeSketch("Trip.md") }
    }

    @Test
    func aSketchKeptForANoteGoesOnceItsLockedOrAMonthOld() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = try await notes(in: app)
        let note = try #require(window.openFileRealPath)
        let draft = SketchDrafts.Draft(id: UUID(), png: Data([1]), size: CGSize(width: 40, height: 20), source: nil)
        let began = Date(timeIntervalSinceReferenceDate: 0)
        let month: TimeInterval = 30 * 24 * 60 * 60
        app.services.sketchDrafts.keep(draft, of: note, now: began)
        #expect(app.services.sketchDrafts.draft(of: note, now: began + month - 1) == draft)
        #expect(app.services.sketchDrafts.draft(of: note, now: began + month) == nil)
        app.services.sketchDrafts.keep(draft, of: note)
        app.services.summaries.noteLocked(at: note)
        #expect(app.services.sketchDrafts.draft(of: note) == nil)
    }

    private static var unfinished: SketchFile {
        var sketch = SketchFile(png: Data([1, 2, 3]), size: CGSize(width: 40, height: 20))
        (sketch.source, sketch.isUnfinished) = ("s.png", true)
        return sketch
    }

    /// Opens the canvas on the open note, holding it open for `meanwhile`.
    private func draw(in window: WorkspaceWindowModel, _ app: TestApp, meanwhile: @escaping @MainActor () async -> Void) async throws {
        app.system.openSketch = Self.unfinished
        app.system.drawsSketch = nil
        app.system.whileSketching = meanwhile
        let draw = try #require(window.document?.renderedEditor.drawSketch)
        _ = await draw(nil, 320)
        app.system.openSketch = nil
    }

    /// `A.md` open, beside `B.md`.
    private func notes(in app: TestApp) async throws -> WorkspaceWindowModel {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        for name in ["A.md", "B.md"] {
            try Data("Text.\n".utf8).write(to: notes.appendingPathComponent(name))
        }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        return window
    }
}
