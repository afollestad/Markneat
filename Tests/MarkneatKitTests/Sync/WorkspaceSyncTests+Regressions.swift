import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What once lost content or never settled between two Macs.
extension WorkspaceSyncTests {
    @Test
    func aRenameThatChangesOnlyCaseSettles() async throws {
        try macA.write("text\n", "note.md")
        try macA.write("inner\n", "ideas/x.md")
        await syncBoth()

        let folder = macA.folder()
        try FileManager.default.moveItem(at: folder.appendingPathComponent("note.md"), to: folder.appendingPathComponent("tmp.md"))
        try FileManager.default.moveItem(at: folder.appendingPathComponent("tmp.md"), to: folder.appendingPathComponent("Note.md"))
        try FileManager.default.moveItem(at: folder.appendingPathComponent("ideas"), to: folder.appendingPathComponent("tmp"))
        try FileManager.default.moveItem(at: folder.appendingPathComponent("tmp"), to: folder.appendingPathComponent("Ideas"))
        for _ in 0..<3 {
            await syncBoth()
        }

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Note.md": "text\n", "Ideas/x.md": "inner\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
        #expect(cloud.files(in: .notes) == expected)
    }

    @Test
    func anEditThatCantBeWrittenHereIsntSentBackOverTheOthers() async throws {
        let url = try macB.write("v1\n", "Locked.md")
        await syncBoth()
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }

        try macA.write("v2\n", "Locked.md")
        await macA.sync()
        await macB.sync()
        await macB.sync()
        await macA.sync()

        #expect(macB.read("Locked.md") == "v1\n")
        #expect(cloud.files(in: .notes)["Locked.md"] == "v2\n")
        #expect(macA.read("Locked.md") == "v2\n")

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        await macB.sync()
        #expect(macB.read("Locked.md") == "v2\n", "Applied once it can be written")
    }

    @Test
    func aConflictCopyOfALongNameFitsTheFileSystem() async throws {
        let stem = String(repeating: "長", count: 80)
        try macA.write("draft\n", "\(stem).md")
        await syncBoth()

        try macA.write("A\n", "\(stem).md")
        try macB.write("B\n", "\(stem).md")
        await syncBoth()
        await syncBoth()

        let copies = macB.files().filter { $0.key.contains("(Conflict from Mac A)") }
        #expect(copies.values.sorted() == ["A\n"])
        #expect(macB.read("\(stem).md") == "B\n")
        #expect(macA.files() == macB.files())
    }

    @Test
    func comingBackToAnEarlierAccountDeletesNothingThere() async throws {
        try macB.write("keep\n", "Keep.md")
        await syncBoth()
        let first = cloud.snapshot()

        cloud.signIn(as: "account-b")
        await macB.restart()
        await macB.sync.resolveAccountChange(.startFresh)

        cloud.restore(first)
        await macB.restart()
        await macB.sync.resolveAccountChange(.merge)
        await macB.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Keep.md": "keep\n"]
        #expect(cloud.files(in: .notes) == expected, "Set aside under the other account, not deleted from this one")
        #expect(macB.files() == expected, "Merging brings them back")
    }

    @Test
    func aDeletionWaitsForAFetchThatSucceeds() async throws {
        try macA.write("v1\n", "File.md")
        await syncBoth()

        // B deletes it offline while A's edit reaches iCloud; B's fetch fails, so it never sees the edit.
        macB.transport.failsFetch = true
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("File.md"))
        try macA.write("v2 edited\n", "File.md")
        await macA.sync()
        await macB.sync()
        #expect(cloud.files(in: .notes)["File.md"] == "v2 edited\n", "Offline, the deletion waits for a fetch that succeeds")

        macB.transport.failsFetch = false
        await macB.sync()
        await macA.sync()
        #expect(macB.read("File.md") == "v2 edited\n", "The edit wins over the deletion")
        #expect(macA.read("File.md") == "v2 edited\n")
        #expect(macA.trashed.isEmpty)
    }

    @Test
    func aFolderBothMacsMadeSettlesOnOneRecord() async throws {
        for mac in [macA, macB] {
            try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent("Ideas"), withIntermediateDirectories: true)
        }
        await macA.sync()
        await macB.sync()
        await syncBoth()
        await syncBoth()
        let sequence = cloud.sequence
        await syncBoth()

        #expect(macA.folders() == ["Ideas"])
        #expect(macB.folders() == ["Ideas"])
        #expect(cloud.records.values.filter { $0.type == .folder }.count == 1)
        #expect(cloud.sequence == sequence, "Nothing more changes once settled")
        #expect(macA.trashed.isEmpty && macB.trashed.isEmpty)
    }

    @Test
    func aFileDeletedInAFolderRenamedAtOnceStaysDeleted() async throws {
        try macA.write("a\n", "Folder/A.md")
        try macA.write("b\n", "Folder/B.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Folder/B.md"))
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Folder"), to: macA.folder().appendingPathComponent("Renamed"))
        await syncBoth()
        await syncBoth()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/A.md": "a\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
    }

    @Test
    func aNewMacsUntouchedNotesGoesWhereNotesWasDeleted() async throws {
        let work = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try await waitUntil { macC.registry.workspace(.notes) == nil }

        #expect(macC.registry.workspaces.map(\.id) == [work.id])
        #expect(macC.trashed == ["Notes"])
        #expect(!cloud.zones.contains(.workspace(.notes)))
    }

    @Test
    func aNewMacsNotesWithNotesInItSyncsAgainWhereNotesWasDeleted() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        try macC.write("written before syncing\n", "Mine.md")
        await macC.start()
        await macC.sync()
        await macC.sync()
        await macA.sync()

        #expect(cloud.files(in: .notes)["Mine.md"] == "written before syncing\n")
        #expect(macA.registry.workspace(.notes) != nil, "Withdrawn, the deletion no longer holds anywhere")
        #expect(macA.read("Mine.md") == "written before syncing\n")
    }

    @Test
    func aNewMacsNotesBeingEditedStaysWhereNotesWasDeleted() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        let welcome = macC.folder().appendingPathComponent(WelcomeTemplate.fileName)
        macC.host.unsaved = [welcome.standardizedFileURL.path]
        await macC.start()
        await macC.sync()
        #expect(macC.registry.workspace(.notes) != nil, "Edits not yet saved wait")

        // Saved: FSEvents' compare finds nothing to send in a workspace waiting to settle, but it settles.
        try macC.write("My own welcome\n", WelcomeTemplate.fileName)
        macC.host.unsaved = []
        macC.sync.dirtyWorkspaces.insert(.notes)
        await macC.sync.syncLocalChanges()
        #expect(macC.sync.store?.state.tombstones.contains(.notes) == false, "Settled by the sync the save led to")
        await macC.sync()

        #expect(macC.registry.workspace(.notes) != nil)
        #expect(macC.trashed.isEmpty)
        #expect(cloud.files(in: .notes)[WelcomeTemplate.fileName] == "My own welcome\n", "Edited, it syncs again")
    }

    @Test
    func aDeletionWithdrawnElsewhereIsSeenByAWholeFetch() async throws {
        _ = try macA.registry.create(named: "Work")
        await syncBoth()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()
        try await waitUntil { macC.registry.workspace(.notes) == nil }

        let macD = SyncTestMac(cloud: cloud, name: "Mac D")
        defer { macD.cleanUp() }
        try macD.write("from D\n", "D.md")
        await macD.start()
        await macD.sync()
        await macD.sync()
        macC.sync.requestRefetch()
        await macC.sync()
        try macC.write("from C\n", "C.md")
        await macC.sync()

        #expect(cloud.files(in: .notes)["C.md"] == "from C\n", "Notes syncs from C again")
        #expect(macC.read("D.md") == "from D\n")
    }

    @Test
    func aDeletionWaitsWhileTheOtherMacsVersionIsHeld() async throws {
        try macA.write("v1\n", "File.md")
        await syncBoth()

        // B deletes it while A edits it; A's edit can't be written on B, so it's held there.
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("File.md"))
        try macA.write("v2\n", "File.md")
        await macA.sync()
        let folder = macB.folder()
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: folder.path) }
        await macB.sync()
        #expect(cloud.files(in: .notes)["File.md"] == "v2\n", "The deletion waits while A's version is held")

        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: folder.path)
        await macB.sync()
        await macA.sync()
        #expect(macB.read("File.md") == "v2\n")
        #expect(macA.read("File.md") == "v2\n")
        #expect(macA.trashed.isEmpty)
    }

    @Test
    func anAccountChoiceInterruptedBeforeItsCarriedOutIsAskedAgain() async throws {
        _ = try macB.registry.create(named: "Work")
        await syncBoth()
        cloud.signIn(as: "account-b")
        await macB.restart()
        #expect(macB.sync.status == .accountChanged)

        // Quitting while starting fresh sets the workspaces aside.
        macB.host.holdsRelease = true
        let choosing = Task { await macB.sync.resolveAccountChange(.startFresh) }
        let host = macB.host
        try await waitUntil { host.releaseWaiter != nil }
        macB.sync.stop()
        macB.host.holdsRelease = false
        macB.host.finishRelease()
        await choosing.value
        await macB.restart()

        #expect(macB.sync.status == .accountChanged, "The choice is asked again rather than taken as made")
    }

    @Test
    func twoFilesRenamedToOneNameAtOnceSettle() async throws {
        try macA.write("from a\n", "a.md")
        try macA.write("from b\n", "b.md")
        await syncBoth()
        let folderA = macA.folder()
        let folderB = macB.folder()
        try FileManager.default.moveItem(at: folderA.appendingPathComponent("a.md"), to: folderA.appendingPathComponent("c.md"))
        try FileManager.default.moveItem(at: folderB.appendingPathComponent("b.md"), to: folderB.appendingPathComponent("c.md"))

        // Each Mac sends before fetching the other's rename, and their syncs keep interleaving.
        for mac in [macA, macB] {
            await mac.sync.reconcile(.notes)
            await mac.transport.sendChanges()
        }
        for _ in 0..<5 {
            await macA.transport.fetchChanges()
            await macB.transport.fetchChanges()
            await macA.transport.sendChanges()
            await macB.transport.sendChanges()
        }
        let settled = cloud.sequence
        await syncBoth()

        #expect(cloud.sequence == settled, "Nothing more changes once settled")
        #expect(Set(cloud.files(in: .notes).keys) == ["Welcome.md", "c.md", "c 2.md"])
        #expect(macA.files() == macB.files())
        #expect(Set(macA.files().values) == [WelcomeTemplate.markdown, "from a\n", "from b\n"])
    }

    @Test
    func aFileItsOwnSaveBringsBackStaysWhereItsFolderMoved() async throws {
        try macA.write("v1\n", "Folder/x.md")
        await syncBoth()

        try macB.write("v2\n", "Folder/x.md")
        await macB.sync()
        // A moves the folder and sends before fetching: its save of `x` conflicts with B's and waits to go again, so B's
        // next fetch brings A's folder at its new path and B's own `x` at the old one.
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Folder"), to: macA.folder().appendingPathComponent("Renamed"))
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.transport.fetchChanges()
        for _ in 0..<2 {
            await syncBoth()
        }

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Renamed/x.md": "v2\n"]
        #expect(macA.files() == expected)
        #expect(macB.files() == expected)
        #expect(macA.folders() == ["Renamed"])
        #expect(macB.folders() == ["Renamed"])
    }

    @Test
    func aLargeFilesOwnSaveComingBackLeavesNothingStaged() async throws {
        try macA.write(String(repeating: "A long line of a long note.\n", count: 30_000), "Long.md")
        await syncBoth()
        await macA.sync()
        macA.sync.requestRefetch()
        await macA.sync()

        let staged = macA.profile.syncDirectory.appendingPathComponent("Staging/Incoming")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staged.path)) ?? []).isEmpty)
    }

    @Test
    func aWithdrawnDeletionStillAskedAboutSettlesInOneWholeFetch() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()
        try macA.registry.delete(work.id)
        await macA.sync()
        await macA.sync()
        await macB.sync()
        #expect(macB.sync.awaitingConfirmation == [work.id])

        // Mac C brings the workspace back: its folder never synced, and holds a note, so the deletion is withdrawn.
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        _ = try macC.registry.adoptSynced(work.id, name: "Work")
        try macC.write("from C\n", "C.md", in: work.id)
        await macC.start()
        await macC.sync()
        await macC.sync()
        macB.sync.requestRefetch()
        await macB.sync()

        #expect(macB.sync.awaitingConfirmation.isEmpty)
        #expect(isUpToDate(macB), "Nothing left to fetch again")
        #expect(macB.read("C.md", in: work.id) == "from C\n")
    }

    @Test(arguments: [false, true])
    func aZoneDeletionStillOwedIsDroppedWhenItsTombstoneIsWithdrawn(seenByAWholeFetch: Bool) async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        await syncBoth()

        // A deletes Work; its tombstone goes, and the zone's deletion waits for the next send.
        try macA.registry.delete(work.id)
        macA.transport.sendBatch()
        #expect(cloud.record(.tombstone(work.id)) != nil)
        #expect(cloud.zones.contains(.workspace(work.id)), "Sent with the tombstone's batch only")
        // Another Mac withdraws the deletion before A sends the zone's.
        _ = cloud.delete(.tombstone(work.id))
        if seenByAWholeFetch {
            macA.sync.requestRefetch()
        }
        await macA.sync()

        #expect(cloud.zones.contains(.workspace(work.id)), "Not deleted without its tombstone")
        #expect(macA.registry.workspace(work.id) != nil, "Withdrawn, it comes back here too")
    }

    @Test
    func aFirstSyncWhoseWholeFetchFallsShortSendsNothingNew() async throws {
        let cloud = SyncTestCloud()
        let first = SyncTestMac(cloud: cloud, name: "First")
        let second = SyncTestMac(cloud: cloud, name: "Second")
        defer {
            first.cleanUp()
            second.cleanUp()
        }
        try first.write("same\n", "Same.md")
        await first.start()
        await first.sync()
        try second.write("same\n", "Same.md")
        second.transport.fallsShort = true
        await second.start()
        await second.sync()
        #expect(cloud.files(in: .notes).count == 2, "Nothing of the second Mac's own goes up before it has seen the account")

        second.transport.fallsShort = false
        await second.sync.syncNow(retryingFailures: true)
        await second.sync()
        await first.sync()

        let expected = ["Welcome.md": WelcomeTemplate.markdown, "Same.md": "same\n"]
        #expect(cloud.files(in: .notes) == expected)
        #expect(first.files() == expected)
        #expect(second.files() == expected)
    }

    @Test
    func aHeldLargeFileDroppedWithItsWorkspaceLeavesNothingStaged() async throws {
        let work = try macA.registry.create(named: "Work")
        let text = String(repeating: "A long line of a long note.\n", count: 30_000)
        try macA.write(text, "Long.md", in: work.id)
        await syncBoth()
        let open = macB.folder(work.id).appendingPathComponent("Long.md").standardizedFileURL.path
        macB.host.unsaved = [open]
        try macA.write(text + "more\n", "Long.md", in: work.id)
        await macA.sync()
        await macB.sync()

        try macB.registry.delete(work.id)

        let staged = macB.profile.syncDirectory.appendingPathComponent("Staging/Incoming")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staged.path)) ?? []).isEmpty)
    }

    @Test
    func syncsOwnWritesNeedNoFetchButAnEditDoes() async throws {
        try macA.write("one\n", "Note.md")
        await syncBoth()
        let fetches = macB.transport.fetches

        // B's write of A's note is seen by FSEvents and compared: nothing to send, so nothing to fetch.
        macB.sync.dirtyWorkspaces.insert(.notes)
        await macB.sync.syncLocalChanges()
        #expect(macB.transport.fetches == fetches)

        try macB.write("two\n", "Note.md")
        macB.sync.dirtyWorkspaces.insert(.notes)
        await macB.sync.syncLocalChanges()
        #expect(macB.transport.fetches == fetches + 1)
        #expect(cloud.files(in: .notes)["Note.md"] == "two\n")
    }

    @Test
    func anEditAfterAFailedConnectionConnectsAgain() async throws {
        cloud.accountFailure = URLError(.notConnectedToInternet)
        await macA.restart()
        #expect(macA.sync.store == nil)

        cloud.accountFailure = nil
        try macA.write("offline\n", "Offline.md")
        macA.sync.dirtyWorkspaces.insert(.notes)
        await macA.sync.syncLocalChanges()

        #expect(macA.sync.store != nil)
        #expect(cloud.files(in: .notes)["Offline.md"] == "offline\n")
    }

    @Test
    func theConflictStemKeepsItsSuffixAndFits() {
        let stem = WorkspaceSync.conflictStem(String(repeating: "x", count: 300), from: "Al's Mac/Studio: 2", pathExtension: "md")
        let emoji = WorkspaceSync.conflictStem("Note", from: String(repeating: "👩‍👩‍👧‍👦", count: 40), pathExtension: "md")

        #expect(stem.hasSuffix(" (Conflict from Al's Mac-Studio- 2)"))
        #expect(stem.utf8.count + ".md".utf8.count + 4 <= 255)
        #expect(emoji.utf8.count + ".md".utf8.count + 4 <= 255)
        #expect(WorkspaceSync.conflictStem("Note", from: " ", pathExtension: "md") == "Note (Conflict from Another Mac)")
    }
}
