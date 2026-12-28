import Foundation
import MarkneatKit
@testable import MarkneatUI
import Observation
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatEditor
import MarkneatEditorCore

/// Images pasted, dropped, or inserted into the open file, as the window shows them coming in: only once copying them
/// takes a moment, where they can be stopped, and stopped as their file closes.
extension WorkspaceWindowModelTests {
    /// An import shows its progress once it has taken `printProgressDelay`, never before nor after it ends; Cancel stops
    /// it, and so does opening another file.
    @Test
    func imageImportsShowOnceTheyTakeAWhile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        try Data("B.\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let importing = try #require(window.document?.renderedEditor.onImportingImages)

        let quick = ImageImportProgress(count: 1)
        try await Self.sleeping(on: app.clock) { importing(quick) }
        quick.finish()
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        let slow = ImageImportProgress(count: 2)
        try await Self.sleeping(on: app.clock) { importing(slow) }
        #expect(window.imageImport == nil)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.imageImport != nil }
        #expect(window.imageImport === slow)
        window.cancelImageImport()
        #expect(slow.copy.isCancelled)
        slow.finish()
        #expect(window.imageImport == nil)

        // An import waiting its turn behind one shown follows it on the sheet; Cancel stops both.
        let first = ImageImportProgress(count: 1)
        let waiting = ImageImportProgress(count: 1)
        try await Self.sleeping(on: app.clock) { importing(first) }
        try await Self.sleeping(on: app.clock) { importing(waiting) }
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.imageImport === first }
        first.finish()
        #expect(window.imageImport === waiting)
        window.cancelImageImport()
        #expect(waiting.copy.isCancelled)
        waiting.finish()
        #expect(window.imageImport == nil)

        let closing = ImageImportProgress(count: 1)
        importing(closing)
        await window.open("B.md")
        #expect(closing.copy.isCancelled)
        #expect(!quick.copy.isCancelled)
    }

    /// Quitting stops images coming in and waits for them to end before saving: cut off, a copy would leave part of a
    /// file in `assets`, and one landing after the save would go unsaved.
    @Test
    func quittingStopsImageImportsFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let progress = ImageImportProgress(count: 1)
        let importing = try #require(window.document?.renderedEditor.onImportingImages)
        importing(progress)

        let quitting = Task { await app.mac.prepareToQuit() }
        try await waitUntil { progress.copy.isCancelled }
        progress.finish()
        #expect(await quitting.value)
    }

    /// Closing a window stops its images coming in and waits for them, as quitting does: once closed, a quit no longer
    /// reaches them.
    @Test
    func closingAWindowStopsItsImageImports() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let progress = ImageImportProgress(count: 1)
        let importing = try #require(window.document?.renderedEditor.onImportingImages)
        importing(progress)

        let closing = Task { await window.deactivate() }
        try await waitUntil { progress.copy.isCancelled }
        progress.finish()
        await closing.value
        #expect(!window.isActive)
    }

    @Test(arguments: [false, true])
    func imagesThatDoNotGoInAreSaidWhereEditorsDoNotBeep(inSource: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.editorsBeep = false
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        try Data("B.\n".utf8).write(to: notes.appendingPathComponent("B.md"))
        let window = await app.window(.internal(.notes), sourceMode: inSource)
        await window.open("A.md")
        let document = try #require(window.document)
        let refused = try #require(inSource ? document.editor.onImagesRefused : document.renderedEditor.onImagesRefused)

        refused(1)
        try await waitUntil { window.refusedImages == 0 }
        refused(2)
        try await waitUntil { window.refusedImages == 0 }
        let said = ["Couldn't Insert the Image", "Couldn't Insert the Images"]
        #expect(app.system.windowNotices == said)

        await window.open("B.md")
        refused(1)
        #expect(window.refusedImages == 0)
        #expect(app.system.windowNotices == said)
    }

    @Test
    func imagesStillComingInAreShownOnceTheNoticeOfOthersIsRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.editorsBeep = false
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let editor = try #require(window.document?.renderedEditor)
        let importing = try #require(editor.onImportingImages)
        let refused = try #require(editor.onImagesRefused)
        let (first, second, next) = (ImageImportProgress(count: 1), ImageImportProgress(count: 2), ImageImportProgress(count: 1))
        for progress in [first, second, next] {
            try await Self.sleeping(on: app.clock) { importing(progress) }
        }
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.imageImport === first }
        let (notice, read) = AsyncStream.makeStream(of: Void.self)
        app.system.whileShowingWindowNotice = { for await _ in notice {} }

        first.finish()
        try await waitUntil { window.imageImport === second }
        refused(1)
        #expect(window.imageImport == nil)
        try await waitUntil { app.system.windowNotices.count == 1 }
        second.finish()
        refused(2)
        #expect(window.imageImport == nil)
        read.finish()
        try await waitUntil { window.imageImport === next }
        #expect(app.system.windowNotices == ["Couldn't Insert the Image", "Couldn't Insert the Images"])
        #expect(!next.copy.isCancelled)
        next.finish()
    }

    @Test
    func imagesThatDoNotGoInOnlyBeepOnTheMac() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("A.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("A.md")
        let document = try #require(window.document)
        #expect(LiveSystem().editorsBeep)
        #expect(document.renderedEditor.onImagesRefused == nil && document.editor.onImagesRefused == nil)
        #expect(document.renderedEditor.onSketchRefused == nil)
    }
}

extension WorkspaceWindowModelTests {
    /// Runs `start`, then waits, at most `waitUntil`'s while, for the sleep it starts on `clock`.
    static func sleeping(on clock: ManualClock, _ start: () -> Void) async throws {
        let count = clock.pendingSleepers + 1
        start()
        let slept = Slept()
        Task {
            await clock.waitForSleepers(count)
            slept.done = true
        }
        try await waitUntil { slept.done }
    }
}

/// Whether a wait has ended, observably, for `waitUntil`.
@MainActor
@Observable
private final class Slept {
    var done = false
}
