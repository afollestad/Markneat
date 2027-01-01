import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A file opened without its folder (`WorkspaceRef.file`), as iOS hands one over.
@MainActor
struct FileAloneTests {
    @Test
    func aFileWhoseFolderIsOutOfReachOpensAlone() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let sibling = try alone.folder.write("# Other\n", to: "Other.md")

        app.services.router.open([file])
        #expect(app.opened.workspaces == [.file(at: file)])
        let window = await app.window(.file(at: file))
        #expect(window.openFile == "Lone.md")
        #expect(window.columnVisibility == .detailOnly)
        #expect(window.children(of: "").map(\.name) == ["Lone.md"])
        #expect(!window.rootUnreadable)

        #expect(app.services.router.destination(for: file) == (window.workspace, "Lone.md"))
        #expect(app.services.router.destination(for: sibling) == (.file(at: sibling), "Other.md"))
        await window.deactivate()
    }

    @Test
    func aFileInAFolderMarkneatReachesOpensThere() async throws {
        let app = TestApp()
        app.system.opensFilesAlone = true
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("# A\n", to: "Docs/a.md")
        #expect(app.services.router.destination(for: file) == (.file(at: file), "a.md"))

        app.services.recents.noteOpened(.folder(at: folder.url))
        #expect(app.services.router.destination(for: file) == (.folder(at: folder.url), "Docs/a.md"))
        let welcome = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Welcome.md")
        #expect(app.services.router.destination(for: welcome) == (.internal(.notes), "Welcome.md"))
    }

    @Test
    func aFileAloneOffersNothingThatNeedsItsFolder() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let window = await app.window(.file(at: file))

        #expect(window.openFile == "Lone.md")
        #expect(!window.reachesFolder)
        #expect(!window.canPin("Lone.md"))
        #expect(!window.canChangeLock(of: "Lone.md"))
        #expect(window.folderDestinations(for: "Lone.md", copying: true).isEmpty)
        #expect(window.tagIndex == nil)
        #expect(app.services.recents.folders.isEmpty)
        await window.deactivate()
    }

    @Test
    func aFileAloneCopiesIntoAWorkspace() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        try Data("# Lone\n\n![](beside.png)\n".utf8).write(to: file)
        let window = await app.window(.file(at: file))
        let destination = try #require(window.workspaceDestinations.first)

        await window.transfer("Lone.md", to: destination.place, copying: true)

        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let copy = try String(contentsOf: notes.appendingPathComponent("Lone.md"), encoding: .utf8)
        #expect(copy == "# Lone\n\n![](beside.png)\n")
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aChangedPasswordSealsAFileAloneAgain() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        try LockedNoteEnvelope.seal(Data("# Lone\n".utf8), with: #require(notes.key)).write(to: file)
        let window = await app.window(.file(at: file))

        #expect(try await notes.changePassword(from: "one", to: "two", hint: nil) == LockedFiles.Left())

        #expect(try LockedNoteEnvelope.open(Data(contentsOf: file), with: #require(notes.key)) == Data("# Lone\n".utf8))
        await window.deactivate()
    }

    @Test
    func aLockedFileAlonesWebImagesAreKeptPrivate() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        try LockedNoteEnvelope.seal(Data("![](https://markneat.test/lone.png)\n".utf8), with: #require(notes.key)).write(to: file)
        await notes.relock()
        let window = await app.window(.file(at: file))
        let image = try #require(URL(string: "https://markneat.test/lone.png"))
        #expect(!ImageReads.isPrivate(image))

        #expect(try await notes.unlock("one", for: file) == .opened)

        try await poll { ImageReads.isPrivate(image) }
        await window.deactivate()
    }

    @Test
    func aShutFileAloneCopiesWithoutAskingForThePassword() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let sealed = try LockedNoteEnvelope.seal(Data("# Lone\n".utf8), with: #require(notes.key))
        try sealed.write(to: file)
        await notes.relock()
        let window = await app.window(.file(at: file))
        let copy = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Lone.md")
        let destination = try #require(window.workspaceDestinations.first)

        let copying = Task { await window.transfer("Lone.md", to: destination.place, copying: true) }
        defer { copying.cancel() }

        try await poll { (try? Data(contentsOf: copy)) == sealed }
        await window.deactivate()
    }

    @Test
    func aFileAlonesSummaryFollowsItsEdits() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let window = await app.window(.file(at: file))
        let summaries = app.services.summaries
        let summary = try #require(window.children(of: "").first.flatMap(window.summary(for:)))
        let watch = summaries.beginWatching(summary)
        await summaries.settled()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let quiet = app.clock.now.advanced(by: .seconds(10))

        document.editor.load("# Lone\n\nWritten since.\n")
        document.editor.onTextChange?()
        await window.saveOpenFile()
        await app.clock.waitForSleep(until: quiet)
        app.clock.advance(by: .seconds(10))

        try await waitUntil { summary.state == .text("Written since.") }
        watch.end()
        await window.deactivate()
    }

    @Test
    func editsToAFileAloneSave() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        document.editor.load("# Edited\n")
        document.editor.onTextChange?()
        await window.deactivate()

        #expect(try String(contentsOf: file, encoding: .utf8) == "# Edited\n")
    }

    @Test
    func aFileAloneIsFollowedWhenRenamedWhileOpen() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))
        let renamed = alone.folder.url.appendingPathComponent("Renamed.md")

        try CoordinatedFiles.move(file, to: renamed)
        try await waitUntil { window.openFile == "Renamed.md" }

        #expect(window.workspace == .file(at: renamed))
        #expect(app.services.restoreSet.windows == [.file(at: renamed)])
        try await waitUntil { window.children(of: "").map(\.name) == ["Renamed.md"] }
        #expect(window.selectedPath == "Renamed.md")
        await window.deactivate()
    }

    /// As a sync app may move it, telling no presenter, while Markneat shows it.
    @Test(arguments: ["Lone.md", "Renamed.md"])
    func aFileAloneMovedUnheardIsFollowed(name: String) async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let window = await app.window(.file(at: file))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        let moved = try alone.folder.folder("Elsewhere").appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: moved)
        app.services.sessions.suspendPresenting()
        app.services.sessions.resumePresenting()

        let place = moved.canonicalFilePath
        try await waitUntil { !session.isDeleted && session.url.canonicalFilePath == place && window.openFile == name }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Typed\n")) }
        await window.saveOpenFile()
        #expect(try String(contentsOf: moved, encoding: .utf8) == "# Typed\n")
        #expect(window.document?.session === session)
        await window.deactivate()
    }

    @Test(arguments: ["Lone.md", "Renamed.md"])
    func aFileAloneRecoveredFromTheTrashOpens(name: String) async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let workspace = WorkspaceRef.file(at: file)
        let trashed = try alone.folder.folder(".Trash").appendingPathComponent("Lone.md")
        try FileManager.default.moveItem(at: file, to: trashed)
        let window = await app.window(workspace)
        #expect(window.root == nil)

        await app.services.lifecycle.enterBackground()
        try FileManager.default.moveItem(at: trashed, to: file.deletingLastPathComponent().appendingPathComponent(name))
        app.services.lifecycle.enterForeground()

        try await waitUntil { window.openFile == name && window.document?.session?.phase == .ready }
        #expect(window.selectedPath == name)
        await window.deactivate()
    }

    /// As Syncthing keeps a note deleted or edited elsewhere, or as one deleted from its folder's window.
    @Test(arguments: [false, true])
    func aFileAlonePutByAsAnEarlierVersionOrDeletedIsNotFollowed(isDeleted: Bool) async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let window = await app.window(.file(at: file))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        let place = try isDeleted ? app.profile.trashDirectory : alone.folder.folder(".stversions")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: file, to: place.appendingPathComponent("Lone~20260101-120000.md"))
        await app.services.lifecycle.enterBackground()
        app.services.lifecycle.enterForeground()
        try await waitUntil { session.isDeleted }

        window.followFileAlone()
        await session.checkDisk()

        #expect(session.isDeleted)
        #expect(window.openFile == "Lone.md")
        #expect(window.workspace == .file(at: file))
        await window.deactivate()

        let reopened = await app.window(window.workspace)
        #expect(reopened.root == nil)
        await reopened.deactivate()
    }

    @Test
    func aFileAloneOpensWhereItMovedWhileClosed() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let workspace = WorkspaceRef.file(at: file)
        app.services.router.open([file])
        let first = await app.window(workspace)
        let renamed = alone.folder.url.appendingPathComponent("Renamed.md")
        try CoordinatedFiles.move(file, to: renamed)
        try await waitUntil { first.openFile == "Renamed.md" }
        await first.deactivate()
        let moved = try alone.folder.folder("Elsewhere").appendingPathComponent("Moved.md")
        try FileManager.default.moveItem(at: renamed, to: moved)

        let window = await app.window(workspace)

        #expect(window.workspace == .file(at: moved))
        #expect(window.openFile == "Moved.md")
        await window.deactivate()
    }

    /// Opened from its new place before the app hears it's in front again, as iOS may have it.
    @Test
    func aFileAloneIsFollowedWhereItMovedInTheBackground() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))
        let renamed = alone.folder.url.appendingPathComponent("Renamed.md")

        await app.services.lifecycle.enterBackground()
        try FileManager.default.moveItem(at: file, to: renamed)
        app.services.router.open([renamed])
        #expect(window.workspace == .file(at: renamed))
        #expect(app.opened.workspaces == [.file(at: file)])

        app.services.lifecycle.enterForeground()
        try await waitUntil { window.openFile == "Renamed.md" }
        #expect(window.document?.session?.isDeleted == false)

        // Before its session looks for it, which needs access to where it is.
        let again = alone.folder.url.appendingPathComponent("Again.md")
        await app.services.lifecycle.enterBackground()
        try FileManager.default.moveItem(at: renamed, to: again)
        window.resumeWatching()
        #expect(window.workspace == .file(at: again))
        await window.deactivate()
    }

    @Test
    func aFileAloneRestoredAfterItsDeletionIsFollowedAgain() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        try FileManager.default.removeItem(at: file)
        await session.checkDisk()
        #expect(session.isDeleted)
        await window.restoreDeletedFile()

        try CoordinatedFiles.move(file, to: alone.folder.url.appendingPathComponent("Renamed.md"))

        try await waitUntil { window.openFile == "Renamed.md" }
        await window.deactivate()
    }

    @Test
    func aDeletedFileAloneShowsAsGoneUntilItsOpenedAgain() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        try FileManager.default.removeItem(at: file)
        await session.checkDisk()
        #expect(session.isDeleted)

        await window.closeDeletedFile()
        #expect(window.root == nil)

        try Data("# Back\n".utf8).write(to: file)
        app.services.router.open([file])
        try await waitUntil { window.openFile == "Lone.md" }
        #expect(app.opened.workspaces == [.file(at: file)])
        await window.deactivate()
    }

    /// As one deleted and put back does.
    @Test
    func aFileAloneOpenedAgainTakesABookmarkThatLeadsToIt() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let window = await app.window(.file(FolderLocation(path: file.path, bookmark: Data())))
        var kept: [WorkspaceRef] = []
        window.onWorkspaceChange = { kept.append($0) }
        let access = window.rootAccess

        app.services.router.open([file])
        app.services.router.open([file])

        guard case .file(let location) = window.workspace else {
            Issue.record("The window left its file")
            return
        }
        #expect(location.isBookmarkCurrent)
        #expect(window.rootAccess !== access)
        #expect(kept.count == 1)
        #expect(app.opened.workspaces.isEmpty)
        await window.deactivate()
    }

    @Test
    func aNewWindowTakesTheLastBookmarkItsFileWasOpenedBy() throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (router, file) = (alone.app.services.router, alone.file)
        router.open([file])
        let first = try #require(router.asOpened(.file(at: file)))
        try FileManager.default.removeItem(at: file)
        try Data("# Again\n".utf8).write(to: file)
        router.open([file])

        let last = try #require(router.asOpened(.file(at: file)))
        #expect(try JSONEncoder().encode(last) != JSONEncoder().encode(first))
    }

    @Test
    func aFilePutWhereTheRestoredOneWasOpens() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let moved = try alone.folder.write("# Moved\n", to: "Moved.md")
        let restored = WorkspaceRef.file(FolderLocation(path: file.path, bookmark: try moved.bookmarkData()))

        app.services.router.open([file])
        let window = await app.window(restored)

        #expect(window.workspace == restored)
        #expect(window.openFile == "Lone.md")
        await window.deactivate()
    }

    @Test
    func aLinkToAFileOutOfReachSaysSoAndKeepsTheWindow() async throws {
        let alone = try FileAlone()
        defer { alone.cleanUp() }
        let (app, file) = (alone.app, alone.file)
        let other = try alone.folder.write("# Other\n", to: "Other.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: other.path)
        app.services.router.open([file])
        let window = await app.window(.file(at: file))

        window.openLink("Other.md")

        #expect(app.opened.workspaces == [.file(at: file)])
        #expect(app.system.notices.first?.contains("“Other.md”") == true)
        await window.deactivate()
    }

    @Test
    func aCopyMadeForMarkneatMovesIntoTheLastUsedWorkspace() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let inbox = try TemporaryFolder()
        defer { inbox.cleanUp() }
        let copy = try inbox.write("# Sent\n", to: "Welcome.md")
        let notes = try #require(app.services.workspaces.directory(for: .notes))

        await app.services.router.openCopy(copy)

        #expect(try String(contentsOf: notes.appendingPathComponent("Welcome 2.md"), encoding: .utf8) == "# Sent\n")
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        #expect(app.services.router.takePendingRequest(for: .internal(.notes)) == .select("Welcome 2.md"))
    }
}

/// A file in a folder that can't be listed, in an app that opens files alone.
@MainActor
private struct FileAlone {
    let app = TestApp()
    let folder: TemporaryFolder
    let file: URL

    init() throws {
        app.system.opensFilesAlone = true
        folder = try TemporaryFolder()
        file = try folder.write("# Lone\n", to: "Lone.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.url.path)
    }

    func cleanUp() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path)
        folder.cleanUp()
        app.cleanUp()
    }
}
