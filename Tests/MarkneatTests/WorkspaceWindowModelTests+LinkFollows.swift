import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The window's side of links following what moves (`WorkspaceWindowModel.followLinks`): auto-naming's follows, the
/// notes saved before one, and a rewrite merged into typing as the window closes.
extension WorkspaceWindowModelTests {
    /// Names an auto-named note takes in pauses while a file operation runs are followed once, from its first to its
    /// last.
    @Test
    func anAutoNamedNotesWaitingNamesFollowAsOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let index = folder.appendingPathComponent("Index.md")
        try Data("[u](Untitled.md)\n".utf8).write(to: index)
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (started, begin) = AsyncStream<Void>.makeStream()
        let busy = Task { await window.serially { begin.yield(); for await _ in gate {} } }
        for await _ in started {
            break
        }

        document.editor.load("# Trip\n")
        document.editor.onTextChange?()
        let first = Task { await window.autoName() }
        try await waitUntil { window.openFile == "Trip.md" && window.waitingNameFollows.count == 1 }
        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        let renamed = Finished()
        let second = Task {
            await window.autoName()
            renamed.isDone = true
        }
        // Joining the follow already waiting, it's done before the operation under way is.
        try await waitUntil { renamed.isDone }
        #expect(window.openFile == "Trip Plans.md")
        #expect(window.waitingNameFollows.count == 1)
        release.finish()
        await busy.value
        await first.value
        await second.value
        #expect(window.runningNameFollow == nil)
        #expect(try String(contentsOf: index, encoding: .utf8) == "[u](Trip%20Plans.md)\n")
        await window.deactivate()
    }

    /// An auto-named note's next name leaves the links its last one took from another note as they were, unsaid: typing
    /// `Kyoto Trip` past a pause at `Kyoto` gives `[[Kyoto]]` back to `Trips/Kyoto.md`, not to the new note.
    @Test
    func anAutoNamedNotesNextNameLeavesTheLinksItsLastTook() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# K\n".utf8).write(to: folder.appendingPathComponent("Trips/Kyoto.md"))
        let index = folder.appendingPathComponent("Index.md")
        try Data("[[Kyoto]]\n".utf8).write(to: index)
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        // Its own link to the other note too, under the name it had.
        document.editor.load("# Kyoto\n\nSee [[Kyoto]]\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "Kyoto.md")
        // The capture said as it happened.
        #expect(window.error != nil)
        window.error = nil
        document.editor.load("# Kyoto Trip\n\nSee [[Kyoto]]\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "Kyoto Trip.md")
        #expect(window.error == nil)
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto]]\n")
        let own = folder.appendingPathComponent("Kyoto Trip.md")
        #expect(try String(contentsOf: own, encoding: .utf8) == "# Kyoto Trip\n\nSee [[Kyoto]]\n")

        // Another operation between leaves what the last found stale: with the other note gone, the link is this one's.
        document.editor.load("# Kyoto\n")
        document.editor.onTextChange?()
        await window.autoName()
        window.error = nil
        await window.moveToTrash("Trips/Kyoto.md")
        document.editor.load("# Kyoto Trip\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(try String(contentsOf: index, encoding: .utf8) == "[[Kyoto Trip]]\n")
        window.autoNameTimer?.cancel()
        await window.deactivate()
    }

    /// A note whose links are being followed from its last name isn't named again until that's done, the follow's
    /// listing finding neither name otherwise, and is named a pause after, though no more is typed.
    @Test
    func anAutoNamedNoteWaitsForItsFollowToBeNamedAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let url = try window.place(of: "Untitled.md")
        let running = NameFollow(first: url, latest: url)
        window.runningNameFollow = running

        document.editor.load("# Trip\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        #expect(running.namesAgain)
        // Once the follow is done, a pause later (a new timer), with no more typing; the pause itself named at once.
        let timer = window.autoNameTimer
        window.finishNameFollow(running)
        #expect(window.runningNameFollow == nil)
        #expect(window.autoNameTimer != timer)
        window.autoNameTimer?.cancel()
        await window.autoName()
        #expect(window.openFile == "Trip.md")
        await window.deactivate()
    }

    /// An operation saves this workspace's open notes before it reads them, and commits their typing, not another
    /// workspace's window's, whose save could wait on a volume gone quiet.
    @Test
    func anOperationSavesOnlyItsOwnWorkspacesNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let other = try TemporaryFolder()
        defer { other.cleanUp() }
        let elsewhere = try other.write("# Elsewhere\n", to: "Elsewhere.md")
        let window = await app.window(.internal(.notes))
        let second = await app.window(.folder(at: other.url))
        await second.open("Elsewhere.md")
        let document = try #require(second.document)
        try await waitUntil { document.isTextLoaded }
        let session = try #require(document.session)
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()
        await document.commitPendingText()

        window.beginRename("Trip.md")
        await window.endRename("Trip.md", to: "Plans")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Plans.md").path))
        #expect(try String(contentsOf: elsewhere, encoding: .utf8) == "# Elsewhere\n")

        document.editor.load("# Typed again\n")
        document.editor.onTextChange?()
        window.beginRename("Plans.md")
        await window.endRename("Plans.md", to: "Trip")
        #expect(String(utf8: MarkdownSerializer.serialize(try #require(session.document)).bytes) == "# Typed\n")
        await second.deactivate()
        await window.deactivate()
    }

    /// A window on a folder inside this workspace has its note's typing committed before an operation here reads it.
    @Test
    func anOperationCommitsANestedWorkspacesTyping() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let sub = notes.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try Data("# Sub\n".utf8).write(to: sub.appendingPathComponent("Sub.md"))
        let window = await app.window(.internal(.notes))
        let nested = await app.window(.folder(at: sub))
        await nested.open("Sub.md")
        let document = try #require(nested.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        window.beginRename("Trip.md")
        await window.endRename("Trip.md", to: "Plans")
        #expect(String(utf8: MarkdownSerializer.serialize(try #require(session.document)).bytes) == "# Typed\n")
        await nested.deactivate()
        await window.deactivate()
    }

    /// A link follow's rewrite merged into a note's typing as its window closes is saved with it, not left for the app
    /// to ask about as edits that wouldn't save.
    @Test
    func closingAWindowSavesARewriteMergedAsItGoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let note = folder.appendingPathComponent("Index.md")
        let base = "# Index\n\nBody\n\n[o](Other.md)\n"
        try Data(base.utf8).write(to: note)
        let window = await app.window(.internal(.notes))
        await window.open("Index.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Mine\n\nBody\n\n[o](Other.md)\n")
        document.editor.onTextChange?()
        await document.commitPendingText()
        let rewritten = "# Index\n\nBody\n\n[o](Archive/Other.md)\n"
        app.services.sessions.rewrites.expect(rewriting: Array(base.utf8), into: Array(rewritten.utf8), at: note, renames: [], isLocked: false)
        // Written as a follow writes it, unannounced: the session learns of it as its save finds it.
        try Data(rewritten.utf8).write(to: note)
        var orphaned = false
        app.services.onOrphanedEdits = { _, _ in orphaned = true }

        await window.deactivate()
        #expect(!orphaned)
        #expect(try String(contentsOf: note, encoding: .utf8) == "# Mine\n\nBody\n\n[o](Archive/Other.md)\n")
    }
}

/// A flag a task sets as it ends, for a test to wait on.
@Observable
private final class Finished {
    var isDone = false
}
