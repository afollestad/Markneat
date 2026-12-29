import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Renames and moves Markneat makes itself (`CoordinatedFiles`), which sync hears at once (`WorkspaceSync.itemMoved`),
/// so another Mac's change pushed before a compare applies where the item is now; and sync's own moves, heard late.
extension WorkspaceSyncTests {
    /// How Markneat moves a note it just saved, through `CoordinatedFiles`: twice, or out of a folder and then that folder,
    /// before sync hears either, as while the main actor is busy; or into a folder made since the last compare.
    enum MarkneatMove: CaseIterable, Sendable {
        case rename
        case renamedTwice
        case intoAnotherFolder
        case intoANewFolder
        case intoANewFolderThenItsRename
        case outThenItsFolderRenamed
    }

    /// Another Mac's edit, pushed before a compare, merges into a note Markneat saved and then moved, where it is now:
    /// the save replaced the file and its identifier, so only hearing of the move finds it. Missed, the edit was written
    /// back at the old path, and the moved note went up as new.
    @Test(arguments: MarkneatMove.allCases)
    func anEditFollowsANoteMarkneatSavedThenMoved(_ move: MarkneatMove) async throws {
        try macA.write("one\ntwo\nthree\n", "Folder/Draft.md")
        await syncBoth()

        let folder = macB.folder()
        let draft = folder.appendingPathComponent("Folder/Draft.md")
        try Data("one\ntwo\nTHREE\n".utf8).write(to: draft, options: .atomic)
        let files = FileOperations(trash: macB.profile.trash)
        let sync: WorkspaceSync = macB.sync
        let heard = sync.movesHeard
        var (path, folders, moves) = ("Folder/Final.md", Set(["Folder"]), 1)
        switch move {
        case .rename:
            _ = try files.rename(draft, to: "Final")
        case .renamedTwice:
            _ = try files.rename(files.rename(draft, to: "Middle"), to: "Final")
            moves = 2
        case .intoAnotherFolder:
            _ = try files.move(draft, into: folder)
            path = "Draft.md"
        case .intoANewFolder:
            let new = try files.createFolder(in: folder)
            _ = try files.move(draft, into: new)
            (path, folders) = (new.lastPathComponent + "/Draft.md", ["Folder", new.lastPathComponent])
        case .intoANewFolderThenItsRename:
            let new = try files.createFolder(in: folder)
            _ = try files.move(draft, into: new)
            _ = try files.rename(new, to: "Trips")
            (path, folders, moves) = ("Trips/Draft.md", ["Folder", "Trips"], 2)
        case .outThenItsFolderRenamed:
            // Spelled as its real path, through `/private` where the temporary folder's `/var` is a link, as by a mover
            // that resolved links: the note's old folder is gone when it's heard.
            let resolved = try #require(realpath(folder.path, nil))
            defer { free(resolved) }
            let real = URL(fileURLWithPath: String(cString: resolved))
            _ = try files.move(real.appendingPathComponent("Folder/Draft.md"), into: real)
            _ = try files.rename(real.appendingPathComponent("Folder"), to: "Renamed")
            (path, folders, moves) = ("Draft.md", ["Renamed"], 2)
        }
        try await waitUntil { sync.movesHeard >= heard + moves }
        try macA.write("ONE\ntwo\nthree\n", "Folder/Draft.md")
        await macA.sync()
        // As `CKSyncEngine` sends on its own: nothing goes ahead of the fetch.
        await macB.transport.sendChanges()
        #expect(cloud.folders(in: .notes) == ["Folder"], "Waits for the fetch")
        await macB.sync.syncNow()
        #expect(cloud.folders(in: .notes) == folders, "Each folder the note is in goes out with it")
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, path: "ONE\ntwo\nTHREE\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macA.trashed.isEmpty)
    }

    /// The note's entry follows the folder Markneat renamed with it, so another Mac's rename of the note, which that Mac
    /// placed in the folder by its old name, moves the saved note here rather than arriving beside it as a second copy;
    /// and the folder's move waits for the fetch, so the engine sending first can't meet that rename as a conflict.
    @Test
    func anotherMacsRenameFollowsANoteSavedInAFolderMarkneatRenamed() async throws {
        try macA.write("one\ntwo\nthree\n", "Folder/Draft.md")
        await syncBoth()

        let folder = macB.folder()
        try Data("one\ntwo\nTHREE\n".utf8).write(to: folder.appendingPathComponent("Folder/Draft.md"), options: .atomic)
        let sync: WorkspaceSync = macB.sync
        let heard = sync.movesHeard
        _ = try FileOperations(trash: macB.profile.trash).rename(folder.appendingPathComponent("Folder"), to: "Renamed")
        try await waitUntil { sync.movesHeard > heard }
        try macA.move("Folder/Draft.md", to: "Folder/Final.md")
        await macA.sync()
        // As `CKSyncEngine` sends on its own.
        await macB.transport.sendChanges()
        #expect(cloud.folders(in: .notes) == ["Folder"], "Waits for the fetch")
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/Final.md": "one\ntwo\nTHREE\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macB.folders() == ["Renamed"])
        #expect(macA.folders() == ["Renamed"])
    }

    /// With no other Mac's change to meet, a move Markneat makes goes out with the compare that follows it.
    @Test
    func aMoveMarkneatMakesGoesOutWithItsCompare() async throws {
        let note = try macB.write("note\n", "Note.md")
        await syncBoth()
        // Up to date, so the fetch after the compare brings nothing of the zone, which would list it.
        await macB.sync()

        let sync: WorkspaceSync = macB.sync
        let heard = sync.movesHeard
        _ = try FileOperations(trash: macB.profile.trash).rename(note, to: "Renamed")
        try await waitUntil { sync.movesHeard > heard }
        await macB.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed.md": "note\n"]
        #expect(cloud.files(in: .notes) == expected)
        await macA.sync()
        #expect(macA.files() == expected)
    }

    /// A rename's changes, queued by its compare, wait once the folder is renamed again before they go: built as they go
    /// out, from entries that followed the second rename, the folder's move would go ahead of the fetch (`itemMoved`).
    @Test
    func changesQueuedBeforeAMoveWaitForTheCompare() async throws {
        try macA.write("draft\n", "Folder/Draft.md")
        await syncBoth()

        let folder = macB.folder()
        let files = FileOperations(trash: macB.profile.trash)
        let sync: WorkspaceSync = macB.sync
        let heard = sync.movesHeard
        _ = try files.rename(folder.appendingPathComponent("Folder"), to: "Foldr")
        try await waitUntil { sync.movesHeard > heard }
        await macB.sync.reconcile(.notes)
        _ = try files.rename(folder.appendingPathComponent("Foldr"), to: "Renamed")
        try await waitUntil { sync.movesHeard > heard + 1 }
        try macA.move("Folder/Draft.md", to: "Folder/Final.md")
        await macA.sync()
        // As `CKSyncEngine` sends on its own, before the fetch.
        await macB.transport.sendChanges()
        #expect(cloud.folders(in: .notes) == ["Folder"], "Waits for the fetch")
        await macB.sync.syncNow()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/Final.md": "draft\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macA.folders() == ["Renamed"])
    }

    /// Sync's own moves are heard too, once its entries followed: here a chain of another Mac's renames, the second onto
    /// the first's old name, whose first, heard, finds the second's note where it began and its own entry where it went.
    /// Followed, two entries would claim one path, which the next compare splits by their records' order, shuffling them.
    @Test
    func movesSyncMakesItselfChangeNothingWhenHeard() async throws {
        try macA.write("draft\n", "Draft.md")
        try macA.write("new\n", "New.md")
        await syncBoth()

        try macA.move("Draft.md", to: "Old.md")
        await macA.sync.reconcile(.notes)
        try macA.move("New.md", to: "Draft.md")
        await macA.sync()
        let sync: WorkspaceSync = macB.sync
        let heard = sync.movesHeard
        await macB.sync()
        try await waitUntil { sync.movesHeard >= heard + 2 }
        #expect(entryPaths(of: macB) == ["Draft.md", "Old.md", "Welcome.md"], "Each note's entry where it is, not two at one path")
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Old.md": "draft\n", "Draft.md": "new\n"]
        #expect(macB.files() == expected)
        #expect(macA.files() == expected)
        #expect(macA.trashed.isEmpty)
        #expect(macB.trashed.isEmpty)
    }

    /// The first half of a case-only rename, heard before the second, leaves the entry: entries hold only what a listing
    /// finds, which skips hidden names, so the note never goes out under one.
    @Test
    func aMoveOntoAHiddenNameLeavesTheEntry() async throws {
        let note = try macB.write("note\n", "note.md")
        await macB.sync()
        let hidden = macB.folder().appendingPathComponent(CoordinatedFiles.temporaryPrefix + "1")
        try FileManager.default.moveItem(at: note, to: hidden)

        macB.sync.itemMoved(from: note, to: hidden)

        #expect(entryPaths(of: macB) == ["Welcome.md", "note.md"])
    }

    /// Where `mac`'s entries in Notes say its items are, sorted.
    private func entryPaths(of mac: SyncTestMac) -> [String] {
        let entries = mac.sync.store?.entries(in: .workspace(.notes)) ?? [:]
        return entries.filter { $0.key.name != SyncRecordID.workspaceName }.values.map(\.path).sorted()
    }
}
