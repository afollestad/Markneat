import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What once lost content or never settled between two Macs.
extension WorkspaceSyncTests {
    /// A whole fetch the transport makes on its own, as after a server check starts over, settles what a refetch that fell
    /// short owed, so a refetch asked for later doesn't wait for Sync Now.
    @Test
    func aWholeFetchClearsAShortfallSyncNowWaitedFor() async {
        await syncBoth()
        macB.sync.wholeFetchFellShort = true
        macB.transport.resetState()
        await macB.sync()

        #expect(!macB.sync.wholeFetchFellShort)
    }

    /// The transport asks for a sync when it would fetch, as when the server is reachable again, and one follows.
    @Test
    func theTransportCanAskForASync() async throws {
        await syncBoth()
        try macA.write("from A\n", "Asked.md")
        await macA.sync()

        let macB = macB
        macB.sync.transportWantsSync()
        try await waitUntil { macB.read("Asked.md") == "from A\n" }
    }

    /// A file a shared note embeds stays in its share when this Mac edits it, which sends it from the server's last version.
    @Test
    func anEditKeepsAFileInItsShare() async throws {
        try macA.write("image\n", "Image.md")
        try macA.write("# Note\n", "Note.md")
        await macA.sync()
        let id = try #require(cloud.fileID("Image.md"))
        let note = try #require(cloud.fileID("Note.md"))
        var shared = try #require(cloud.record(id))
        shared.parent = note.name
        cloud.plant(shared)
        await macA.sync()

        try macA.write("edited\n", "Image.md")
        await macA.sync()

        #expect(cloud.files(in: .notes)["Image.md"] == "edited\n")
        #expect(cloud.record(id)?.parent == note.name)
    }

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
    func aChangeHeldForUnsavedEditsComesAgainAfterACrash() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        macB.host.unsaved = [macB.folder().appendingPathComponent("Plan.md").standardizedFileURL.path]
        try macA.write("# Plan 2\n", "Plan.md")
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Plan.md") == "# Plan\n")

        macB.host.unsaved = []
        try await macB.crash()
        await macB.sync()
        #expect(macB.read("Plan.md") == "# Plan 2\n")
        let resets = macB.transport.resets
        await macB.sync()
        #expect(macB.transport.resets == resets)
    }

    /// A large file held for unsaved edits keeps the copy that arrived, and takes it once they're saved, rather than
    /// fetching everything again for it.
    @Test
    func aHeldLargeFileAppliesFromItsDownloadOnceSaved() async throws {
        let text = String(repeating: "A long line of a long note.\n", count: 30_000)
        try macA.write(text, "Long.md")
        await syncBoth()
        macB.host.unsaved = [macB.folder().appendingPathComponent("Long.md").standardizedFileURL.path]
        try macA.write(text + "more\n", "Long.md")
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Long.md") == text, "Held for the unsaved edits")
        let resets = macB.transport.resets

        macB.host.unsaved = []
        await macB.sync()

        #expect(macB.read("Long.md") == text + "more\n")
        #expect(macB.transport.resets == resets, "Taken from the copy kept, not fetched again")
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

    /// The workspaces' folder is reached through a symlink (`/var` → `/private/var`), as monitors never report it.
    @Test
    func aChangeMarksOnlyTheWorkspaceItIsIn() throws {
        _ = try macA.registry.create(named: "Work")
        let notes = FileTreeLister.realPath(of: try #require(macA.registry.directory(for: .notes)))
        try macA.write("one\n", "Note.md")
        macA.sync.dirtyWorkspaces = []

        macA.sync.filesChanged([WorkspaceFileEvent(path: notes + "/Note.md", flags: [.modified])])
        #expect(macA.sync.dirtyWorkspaces == [.notes])
    }

    @Test
    func aBuildWithoutTheContainerCantSync() async {
        cloud.accountFailure = SyncTransportError.unentitled
        await macA.restart()

        #expect(macA.sync.status == .unavailable)
        #expect(macA.sync.store == nil)
        #expect(macA.sync.sharingAvailability(in: .notes) == .unavailable("This build of Markneat can't use iCloud."))
    }

    @Test
    func theConflictStemKeepsItsSuffixAndFits() {
        let conflictStem = { (name: String, mac: String) in
            SyncFileWriter.copyStem(name, labeled: SyncFileWriter.conflictLabel(from: mac), pathExtension: "md")
        }
        let stem = conflictStem(String(repeating: "x", count: 300), "Al's Mac/Studio: 2")
        let emoji = conflictStem("Note", String(repeating: "👩‍👩‍👧‍👦", count: 40))

        #expect(stem.hasSuffix(" (Conflict from Al's Mac-Studio- 2)"))
        #expect(stem.utf8.count + ".md".utf8.count + 4 <= 255)
        #expect(emoji.utf8.count + ".md".utf8.count + 4 <= 255)
        #expect(conflictStem("Note", " ") == "Note (Conflict from another device)")
    }

    /// A line merge of two envelopes would open with no key.
    @Test
    func aNoteLockedOnBothMacsKeepsBothVersions() async throws {
        let key = NoteKey.unstretched()
        try macA.write("first\nlast\n", "Note.md")
        await syncBoth()
        let id = try #require(cloud.fileID("Note.md"))
        #expect(macA.sync.store?.baseContent(id) != nil)

        try MarkdownFileStore.lock(macA.folder().appendingPathComponent("Note.md"), with: key)
        try MarkdownFileStore.lock(macB.folder().appendingPathComponent("Note.md"), with: key)
        await syncBoth()
        await syncBoth()

        #expect(macA.files() == macB.files())
        for path in ["Note.md", "Note (Conflict from Mac A).md"] {
            let data = try Data(contentsOf: macA.folder().appendingPathComponent(path))
            #expect(try LockedNoteEnvelope.open(data, with: key) == Data("first\nlast\n".utf8))
        }
        #expect(macA.sync.store?.baseContent(id) == nil)
        #expect(macB.sync.store?.baseContent(id) == nil)
    }
}
