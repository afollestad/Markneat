import Foundation
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit

/// Moving a note another person shares with this account, which goes through its share (`WorkspaceSync.moveSharedNote`),
/// and the images brought into it.
extension WorkspaceWindowModelTests {
    private static let sharedRoot = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "file-plan")

    /// Syncs `app` over a stub with `Trips/Plan.md` placed in Notes, which "owner" shares with this account with the
    /// image it shows (`assets/<image>.png`), as once it arrived; and `Archive`, a folder of the person's own.
    func placeSharedNote(in app: TestApp, image name: String = "p") async throws -> (sync: WorkspaceSync, notes: URL) {
        let sync = WorkspaceSync.stubbed(for: app, sharedTransport: StubSyncTransport())
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
        )
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips/assets"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try Data("![p](assets/\(name).png)\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: notes.appendingPathComponent("Trips/assets/\(name).png"))
        app.services.iCloud.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.shared?.store != nil }
        let shared = try #require(sync.shared)
        let image = SyncRecordID(zone: Self.sharedRoot.zone, name: "file-p")
        var note = SyncBaseStore.Base()
        note.path = "Plan.md"
        note.name = "Plan.md"
        note.shareName = "share-plan"
        var media = SyncBaseStore.Base()
        media.path = "assets/\(name).png"
        media.name = "\(name).png"
        media.parent = Self.sharedRoot.name
        shared.store?.setBase(Self.sharedRoot, note)
        shared.store?.setBase(image, media)
        shared.store?.setEntry(Self.sharedRoot, SyncBaseStore.Entry(path: "Trips/Plan.md", isFolder: false))
        shared.store?.setEntry(image, SyncBaseStore.Entry(path: "Trips/assets/\(name).png", isFolder: false))
        shared.setPlaced(SharePlacement(workspace: .notes, folder: "Trips"), of: Self.sharedRoot)
        return (sync, notes)
    }

    @Test
    func aSharedNoteMovesThroughItsShareWithItsImageItsLinksAsWritten() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let mine = notes.appendingPathComponent("Mine.md")
        try Data("![p](Trips/assets/p.png) [plan](Trips/Plan.md)\n".utf8).write(to: mine)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open("Trips/Plan.md")

        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }

        #expect(try contents(of: notes.appendingPathComponent("Archive/Plan.md")) == "![p](assets/p.png)\n")
        #expect(try contents(of: mine) == "![p](Archive/assets/p.png) [plan](Archive/Plan.md)\n")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/assets/p.png").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive"))
        #expect(window.openFile == "Archive/Plan.md")
        #expect(manager.undoActionName == "Move")
        window.beginRename("Archive/Plan.md")

        await settle(window) { manager.undo() }
        #expect(window.renaming == nil)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/assets/p.png").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Plan.md").path))
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Trips"))
        #expect(window.openFile == "Trips/Plan.md")
        #expect(try contents(of: mine) == "![p](Trips/assets/p.png) [plan](Trips/Plan.md)\n")

        await settle(window) { manager.redo() }
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive"))
        #expect(try contents(of: notes.appendingPathComponent("Archive/Plan.md")) == "![p](assets/p.png)\n")
        #expect(try contents(of: mine) == "![p](Archive/assets/p.png) [plan](Archive/Plan.md)\n")
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNotesOwnLinkToItsImageStaysAsWritten() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try Data("![[Trips/assets/p.png]]\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        let window = await app.window(.internal(.notes))

        await window.transfer("Trips/Plan.md", into: "Archive", copying: false)
        #expect(try contents(of: notes.appendingPathComponent("Archive/Plan.md")) == "![[Trips/assets/p.png]]\n")
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aNoteMovedLeavesLinksInASharedNoteAsWritten() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try Data("[m](../Mine.md)\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        try Data("mine\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        try Data("[m](Mine.md)\n".utf8).write(to: notes.appendingPathComponent("Other.md"))
        let window = await app.window(.internal(.notes))

        await window.transfer("Mine.md", into: "Archive", copying: false)
        #expect(try contents(of: notes.appendingPathComponent("Other.md")) == "[m](Archive/Mine.md)\n")
        #expect(try contents(of: notes.appendingPathComponent("Trips/Plan.md")) == "[m](../Mine.md)\n")
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNoteRedoneIntoAFolderDeletedSinceStaysWhereItIs() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }
        await settle(window) { manager.undo() }
        try FileManager.default.removeItem(at: notes.appendingPathComponent("Archive"))

        await settle(window) { manager.redo() }
        #expect(window.error != nil)
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive").path))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Trips"))
        await window.deactivate()
        sync.stop()
    }

    /// `Inbox` and `Fresh` are made once sync started, so no sync holds them as the move and its undo leave them.
    @Test
    func aSharedNoteLeavesTheFolderItWasInButNotItsOwnFolders() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        let inbox = try #require(sync.moveSharedNote(at: notes.appendingPathComponent("Trips/Plan.md"), into: notes.appendingPathComponent("Inbox")))
        sync.removeFoldersEmptied(by: inbox)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips").path))
        let mine = notes.appendingPathComponent("Mine.md")
        try Data("[[Inbox/Plan]]\n".utf8).write(to: mine)
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Fresh"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Inbox/Plan.md", into: "Fresh", copying: false) }
        #expect(try contents(of: mine) == "[[Fresh/Plan]]\n")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Inbox").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Inbox/assets").path))
        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Inbox/Plan.md").path))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Fresh").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Fresh/assets").path))
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    /// The undo puts it in a folder named after it.
    @Test
    func aSharedNoteUndoneOntoItsTakenPlaceIsFollowedAndRedoneFromWhereItWent() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let mine = notes.appendingPathComponent("Mine.md")
        try Data("![p](Trips/assets/p.png) [plan](Trips/Plan.md)\n".utf8).write(to: mine)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }
        try Data("own\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))

        await settle(window) { manager.undo() }
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Trips/Plan"))
        #expect(try contents(of: mine) == "![p](Trips/Plan/assets/p.png) [plan](Trips/Plan/Plan.md)\n")

        await settle(window) { manager.redo() }
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive"))
        #expect(try contents(of: notes.appendingPathComponent("Trips/Plan.md")) == "own\n")
        #expect(try contents(of: mine) == "![p](Archive/assets/p.png) [plan](Archive/Plan.md)\n")
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    /// `Mine.md`'s wiki link could lead to either `Plan`: the move reports it, not again on its redo; and it's named
    /// once though it can't follow the note or its image.
    @Test
    func aSharedNoteMoveReportsOnceANoteItCantFollow() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        // An image whose name `Mine.md` doesn't hold.
        let (sync, notes) = try await placeSharedNote(in: app, image: "map")
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Own"), withIntermediateDirectories: true)
        try Data("own\n".utf8).write(to: notes.appendingPathComponent("Own/Plan.md"))
        let mine = notes.appendingPathComponent("Mine.md")
        try Data("[[Plan]]\n".utf8).write(to: mine)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }
        #expect(window.error != nil)
        window.error = nil
        await settle(window) { manager.undo() }
        window.error = nil
        await settle(window) { manager.redo() }
        #expect(window.error == nil)

        await settle(window) { manager.undo() }
        try Data("![p](Trips/assets/map.png) [plan](Trips/Plan.md)\n".utf8).write(to: mine)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: mine.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: mine.path) }
        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", into: "Archive", copying: false) }
        let message = try #require(window.error?.message)
        #expect(message.components(separatedBy: "“Mine.md”").count == 2, "\(message)")
        await window.deactivate()
        sync.stop()
    }

    /// Back from another workspace into a folder named after it, as its place was taken, it's remembered there.
    @Test
    func aSharedNoteBackFromAnotherWorkspaceKeepsWhatWasRememberedOfIt() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let work = try app.services.workspaces.create(named: "Work")
        let state = app.services.workspaceState
        let notesWorkspace = WorkspaceRef.internal(.notes)
        state.allowRemoteImages("Trips/Plan.md", in: notesWorkspace)
        let window = await app.window(notesWorkspace)
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", to: .workspace(.internal(work.id), folder: ""), copying: false) }
        try Data("own\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
        await settle(window) { manager.undo() }

        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Trips/Plan"))
        #expect(state.allowsRemoteImages("Trips/Plan/Plan.md", in: notesWorkspace))
        #expect(!state.allowsRemoteImages("Trips/Plan.md", in: notesWorkspace))
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aFolderHoldingASharedNoteTakesItsPlacementAlongButStaysInItsWorkspace() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let work = try app.services.workspaces.create(named: "Work")
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Trips", to: .workspace(.internal(work.id), folder: ""), copying: false) }
        #expect(window.error?.message == "“Plan.md”, which is shared with you, takes its files with it. Move that note on its own.")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        window.error = nil
        await asOneEvent(manager) { await window.transfer("Trips/assets", to: .workspace(.internal(work.id), folder: ""), copying: false) }
        #expect(window.error?.title == "Couldn't Move “assets”")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/assets/p.png").path))
        window.error = nil

        await asOneEvent(manager) { await window.transfer("Trips", into: "Archive", copying: false) }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Trips/assets/p.png").path))
        try await waitUntil { sync.placement(of: Self.sharedRoot)?.folder == "Archive/Trips" }
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Archive/Trips"))
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func aSharedNoteMovesToAnotherICloudWorkspaceButNotAFolderWorkspace() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        let work = try app.services.workspaces.create(named: "Work")
        let workFolder = try #require(app.services.workspaces.directory(for: work.id))
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open("Trips/Plan.md")

        await asOneEvent(manager) {
            await window.transfer("Trips/Plan.md", to: .workspace(.folder(at: folder.url), folder: ""), copying: false)
        }
        #expect(window.error?.title == "Couldn't Move “Plan.md”")
        #expect(window.openFile == "Trips/Plan.md", "It opens again where it stayed")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("Plan.md").path))
        window.error = nil

        await asOneEvent(manager) { await window.transfer("Trips/Plan.md", to: .workspace(.internal(work.id), folder: ""), copying: false) }
        #expect(try contents(of: workFolder.appendingPathComponent("Plan.md")) == "![p](assets/p.png)\n")
        #expect(FileManager.default.fileExists(atPath: workFolder.appendingPathComponent("assets/p.png").path))
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: work.id, folder: ""))

        await settle(window) { manager.undo() }
        #expect(try contents(of: notes.appendingPathComponent("Trips/Plan.md")) == "![p](assets/p.png)\n")
        #expect(sync.shared?.placed(Self.sharedRoot) == SharePlacement(workspace: .notes, folder: "Trips"))
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    /// A note of the person's own dropped after the shared note it shows and links to, in one drop to another
    /// workspace, finds them where they went.
    @Test
    func aNoteDroppedWithASharedNoteFindsItsFilesWhereTheyWent() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try Data("![p](Trips/assets/p.png) [plan](Trips/Plan.md)\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        let work = try app.services.workspaces.create(named: "Work")
        let workFolder = try #require(app.services.workspaces.directory(for: work.id))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let landings = DropLandings()

        await asOneEvent(manager) {
            for path in ["Trips/Plan.md", "Mine.md"] {
                await window.transfer(path, to: .workspace(.internal(work.id), folder: ""), copying: false, landings: landings)
            }
        }
        #expect(FileManager.default.fileExists(atPath: workFolder.appendingPathComponent("assets/p.png").path))
        #expect(try contents(of: workFolder.appendingPathComponent("Mine.md")) == "![p](assets/p.png) [plan](Plan.md)\n")
        #expect(window.error == nil)
        await window.deactivate()
        sync.stop()
    }

    @Test
    func imagesBroughtIntoASharedNoteGoIntoItsShare() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try Data("# Mine\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        let window = await app.window(.internal(.notes))

        await window.open("Trips/Plan.md")
        let shared = try #require(window.document)
        try await waitUntil { shared.session?.phase == .ready }
        let claim = try #require(shared.renderedEditor.assetClaim?())
        #expect(claim.holds(notes.appendingPathComponent("Trips/assets/p.png")))
        #expect(shared.editor.assetClaim?()?.holds(notes.appendingPathComponent("Trips/assets/p.png")) == true)

        await window.open("Mine.md")
        let mine = try #require(window.document)
        try await waitUntil { mine.session?.phase == .ready }
        #expect(mine.renderedEditor.assetClaim?() == nil)
        await window.deactivate()
        sync.stop()
    }
}
