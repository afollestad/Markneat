import Foundation
import Testing

@testable import MarkneatKit

/// Folder moves and what moved into them reaching other Macs apart, as when a send is cut short or two Macs move at once:
/// what's still named by a folder's old place goes where the folder went.
extension WorkspaceSyncTests {
    /// A note put in a folder inside one then renamed, with only the renamed folder's own change sent: C, asleep through
    /// both, finds the note at the old name.
    @Test
    func aRenameSentWithoutItsNotesStaysOnAMacThatSleptThroughAMoveInsideIt() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("note\n", "Home/Note.md")
        try macA.write("kept\n", "Home/Sub/Kept.md")
        await syncBoth()
        await macC.sync()

        try macA.move("Home/Note.md", to: "Home/Sub/Note.md")
        await macA.sync()
        try macA.move("Home", to: "Trip")
        try await sendOnly("Trip", from: macA)
        await macC.sync()
        #expect(macC.folders() == ["Trip", "Trip/Sub"], "C doesn't make the old folder again")

        try await settle([macA, macB, macC], on: ["Trip/Sub/Note.md": "note\n", "Trip/Sub/Kept.md": "kept\n"], folders: ["Trip", "Trip/Sub"])
    }

    /// As above, with B holding the note's move back for its unsaved edits until the rename has come.
    @Test
    func aMoveInsideAFolderHeldForUnsavedEditsFollowsTheFoldersRename() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("kept\n", "Home/Sub/Kept.md")
        await syncBoth()

        macB.host.unsaved = [macB.folder().appendingPathComponent("Home/Note.md").standardizedFileURL.path]
        try macA.move("Home/Note.md", to: "Home/Sub/Note.md")
        await macA.sync()
        await macB.sync()
        #expect(macB.read("Home/Note.md") == "note\n", "Held")
        try macA.move("Home", to: "Trip")
        try await sendOnly("Trip", from: macA)
        macB.host.unsaved.insert(macB.folder().appendingPathComponent("Trip/Note.md").standardizedFileURL.path)
        await macB.sync()
        #expect(macB.read("Trip/Note.md") == "note\n", "Still held")
        macB.host.unsaved = []
        await macB.sync()
        #expect(macB.folders() == ["Trip", "Trip/Sub"], "B doesn't make the old folder again")

        try await settle([macA, macB], on: ["Trip/Sub/Note.md": "note\n", "Trip/Sub/Kept.md": "kept\n"], folders: ["Trip", "Trip/Sub"])
    }

    /// A folder moved into one that B renames before it hears of the move, whichever Mac hears of both first.
    @Test(arguments: [[0, 1, 2], [1, 0, 2], [2, 0, 1]])
    func aFolderMovedIntoOneRenamedElsewhereLandsInItOnce(order: [Int]) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("b\n", "Drafts/b.md")
        try macA.write("c\n", "Work/c.md")
        await syncBoth()
        await macC.sync()

        try macA.move("Drafts", to: "Work/Drafts")
        try macB.move("Work", to: "Projects")
        for mac in [macA, macB] {
            await mac.sync.reconcile(.notes)
            mac.transport.sendBatch()
        }

        try await settle(
            order.map { [macA, macB, macC][$0] },
            on: ["Projects/Drafts/b.md": "b\n", "Projects/c.md": "c\n"],
            folders: ["Projects", "Projects/Drafts"]
        )
    }

    /// B renames a folder inside one A renamed, before hearing of that: both renames stand, for the folder as for its notes,
    /// though A's own change of it was still to go.
    @Test
    func aFolderRenamedInsideOneWhoseRenameWasPartlySentKeepsBothRenames() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("plan\n", "Home/Sub/Plan.md")
        await syncBoth()

        try macA.move("Home", to: "Trip")
        try await sendOnly("Trip", from: macA)
        try macB.move("Home/Sub", to: "Home/Plans")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        macA.transport.sendBatch()

        try await settle([macA, macB], on: ["Trip/Note.md": "note\n", "Trip/Plans/Plan.md": "plan\n"], folders: ["Trip", "Trip/Plans"])
    }

    /// A puts a note in a folder that B renames before hearing of it, then renames the folder holding that one: the note
    /// follows both renames on every Mac.
    @Test
    func aNoteMovedIntoAFolderRenamedElsewhereAsItsParentIsRenamedHereFollowsBoth() async throws {
        try macA.write("moved\n", "Moved.md")
        try macA.write("plan\n", "Home/Sub/Plan.md")
        await syncBoth()
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        await macC.sync()

        try macA.move("Moved.md", to: "Home/Sub/Moved.md")
        await macA.sync()
        try macB.move("Home/Sub", to: "Home/Plans")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try macA.move("Home", to: "Trip")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()

        try await settle(
            [macA, macB, macC], on: ["Trip/Plans/Moved.md": "moved\n", "Trip/Plans/Plan.md": "plan\n"], folders: ["Trip", "Trip/Plans"]
        )
    }

    /// B moves a note out of a folder that A renames before hearing of it: A only carried the note, so both stand.
    @Test
    func aNoteMovedElsewhereAsItsFolderIsRenamedHereKeepsItsMove() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("kept\n", "Home/Kept.md")
        try macA.write("a\n", "Archive/a.md")
        await syncBoth()

        try macA.move("Home", to: "Trip")
        try macB.move("Home/Note.md", to: "Archive/Note.md")
        for mac in [macB, macA] {
            await mac.sync.reconcile(.notes)
            mac.transport.sendBatch()
        }

        try await settle(
            [macA, macB], on: ["Archive/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Archive/a.md": "a\n"], folders: ["Archive", "Trip"]
        )
    }

    /// The other way around: B's change conflicts with A's, which had the note in the renamed folder, and waits for the
    /// folder's rename rather than going out by its old name.
    @Test
    func aNoteRenamedHereInAFolderRenamedElsewhereWaitsForTheFoldersRename() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("plan\n", "Home/Sub/Plan.md")
        await syncBoth()

        try macA.move("Home", to: "Trip")
        await macA.sync()
        try macB.move("Home/Note.md", to: "Home/Other.md")
        try macB.move("Home/Sub", to: "Home/Plans")
        await macB.sync.reconcile(.notes)
        await macB.transport.sendChanges()

        try await settle([macA, macB], on: ["Trip/Other.md": "note\n", "Trip/Plans/Plan.md": "plan\n"], folders: ["Trip", "Trip/Plans"])
    }

    /// B edits a note before hearing that A moved it to a new folder, at a renamed one's old name: it isn't put in the renamed
    /// one.
    @Test
    func aNoteEditedAsItMovesToANewFolderAtAnOldNameGoesThere() async throws {
        try macA.write("old\n", "Inbox/Old.md")
        try macA.write("note\n", "Drafts/Note.md")
        try macA.write("kept\n", "Drafts/Kept.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2025")
        await syncBoth()

        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Inbox"), withIntermediateDirectories: false)
        try macA.move("Drafts/Note.md", to: "Inbox/Note.md")
        await macA.sync()
        try macB.write("edited\n", "Drafts/Note.md")
        await macB.sync.reconcile(.notes)
        await macB.transport.sendChanges()

        try await settle(
            [macA, macB], on: ["Inbox/Note.md": "edited\n", "Inbox 2025/Old.md": "old\n", "Drafts/Kept.md": "kept\n"],
            folders: ["Drafts", "Inbox", "Inbox 2025"]
        )
    }

    /// A moves a folder out of one it then renames, and B, before hearing of either, edits a note in the first and adds
    /// another: both go with the folder moved out, not into the renamed one.
    @Test
    func notesInAFolderMovedOutOfOneRenamedSinceFollowIt() async throws {
        try macA.write("note\n", "Home/Sub/Note.md")
        try macA.write("kept\n", "Home/Kept.md")
        await syncBoth()

        try macA.move("Home/Sub", to: "Sub")
        try await sendOnly("Sub", from: macA)
        try macA.move("Home", to: "Trip")
        try macB.write("edited\n", "Home/Sub/Note.md")
        try macB.write("new\n", "Home/Sub/New.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()

        try await settle(
            [macA, macB], on: ["Sub/Note.md": "edited\n", "Sub/New.md": "new\n", "Trip/Kept.md": "kept\n"], folders: ["Sub", "Trip"]
        )
    }

    /// A conflict left for the fetch keeps no downloaded copy.
    @Test
    func aLargeNoteEditedAsItMovesToAnotherFolderLeavesNothingStaged() async throws {
        let long = String(repeating: "A long line of a long note.\n", count: 30_000)
        try macA.write(long, "Home/Long.md")
        try macA.write("a\n", "Archive/a.md")
        await syncBoth()

        try macA.move("Home/Long.md", to: "Archive/Long.md")
        await macA.sync()
        try macB.write(long + "edited\n", "Home/Long.md")
        await macB.sync.reconcile(.notes)
        await macB.transport.sendChanges()
        await macB.sync.syncAndWait()

        #expect(macB.read("Archive/Long.md") == long + "edited\n")
        let staged = macB.profile.syncDirectory.appendingPathComponent("Staging/Incoming")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: staged.path)) ?? []).isEmpty)
    }

    /// B edits a note whose folder's rename went without it, then A makes a new folder at the old name: the note stays in the
    /// renamed one.
    @Test
    func aNoteInAPartlySentRenameStaysAsANewFolderTakesTheOldName() async throws {
        try macA.write("note\n", "Inbox/Note.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2025")
        try await sendOnly("Inbox 2025", from: macA)
        try macB.write("edited\n", "Inbox/Note.md")
        await macB.sync.reconcile(.notes)
        await macB.transport.sendChanges()

        try macA.write("new\n", "Inbox/New.md")
        try await settle(
            [macA, macB], on: ["Inbox 2025/Note.md": "edited\n", "Inbox/New.md": "new\n"], folders: ["Inbox", "Inbox 2025"]
        )
    }

    /// Another Mac's move of a note with unsaved edits here waits for them. The note's save conflicts after each compare until
    /// then, and asks for no fetch, which would bring nothing new.
    @Test
    func aConflictOverANoteHeldForUnsavedEditsAsksForNoFetch() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("a\n", "Archive/a.md")
        await syncBoth()

        try macA.move("Home/Note.md", to: "Archive/Note.md")
        await macA.sync()
        let open = try macB.write("changed\n", "Home/Note.md")
        macB.host.unsaved = [open.standardizedFileURL.path]
        await macB.sync()
        let fetches = macB.transport.fetches
        await macB.sync()
        #expect(macB.read("Home/Note.md") == "changed\n", "Held")
        #expect(macB.transport.fetches == fetches + 1)
    }

    /// A gave another folder the name B gives this one, so B's rename finds it taken on A: what stays behind there didn't
    /// move back. Which folder keeps the name goes by their random IDs, hence the repeats.
    @Test(arguments: 0..<6)
    func aRenameToANameTakenHereLeavesEveryMacAlike(_: Int) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try await writeHome()
        await macC.sync()
        try move("Home/Sub", to: "Trip", on: macA)
        try macB.move("Home", to: "Trip")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        for _ in 0..<3 {
            await macA.sync()
            await macB.sync()
            await macC.sync()
        }
        for mac in [macB, macC] {
            #expect(mac.files() == macA.files(), "\(mac.name)")
            #expect(mac.folders() == macA.folders(), "\(mac.name)")
        }
        #expect(macA.files().count == 4, "Nothing is lost or doubled")
    }

    @Test
    func aFileICloudRefusedStaysRefusedAsItsFolderMoves() async throws {
        try await writeHome()
        cloud.contentLimit = 20
        try macA.write(String(repeating: "long ", count: 10), "Home/Note.md")
        await macA.sync()
        let note = try #require(cloud.fileID("Home/Note.md"))
        #expect(macA.sync.store?.tooLarge(note) != nil)
        try move("Home", to: "Trip", on: macA)
        await macA.sync()
        #expect(macA.sync.store?.tooLarge(note) != nil)
    }

    /// C renames a folder to the name of one it hasn't heard of, and B renames it otherwise. Which record keeps the shared name
    /// goes by their IDs, so each round's Macs may settle on either; but always alike.
    @Test
    func aFolderRenamedOnTwoMacsOnceToATakenNameEndsAlikeOnEveryMac() async throws {
        for _ in 0..<6 {
            let cloud = SyncTestCloud()
            let macs = ["A", "B", "C"].map { SyncTestMac(cloud: cloud, name: "Mac \($0)") }
            defer { macs.forEach { $0.cleanUp() } }
            for mac in macs {
                await mac.start()
            }
            try macs[0].write("note\n", "Home/Note.md")
            try macs[0].write("plan\n", "Home/Sub/Plan.md")
            for mac in macs {
                await mac.sync()
            }

            try FileManager.default.createDirectory(at: macs[0].folder().appendingPathComponent("Old"), withIntermediateDirectories: false)
            await macs[0].sync()
            await macs[1].sync()
            try macs[2].move("Home", to: "Old")
            await macs[2].sync()
            try macs[1].move("Home", to: "Trip")
            for mac in [macs[1]] + macs + macs + macs {
                await mac.sync()
            }

            #expect(macs[0].files().values.sorted() == ["note\n", "plan\n", WelcomeTemplate.markdown].sorted())
            for mac in macs.dropFirst() {
                #expect(mac.files() == macs[0].files(), "\(mac.name)")
                #expect(mac.folders() == macs[0].folders(), "\(mac.name)")
            }
            #expect(!macs[0].folders().contains("Home"))
        }
    }

    /// A new folder at a renamed one's old name, and a note moved from the renamed one back into it, whose change reaches B
    /// before the new folder's own: it isn't put back in the renamed one.
    @Test
    func aNoteMovedBackToARenamedFoldersOldNameGoesThereAheadOfTheNewFolder() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("kept\n", "Home/Kept.md")
        await syncBoth()
        try macA.move("Home", to: "Trip")
        await syncBoth()

        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Home"), withIntermediateDirectories: false)
        try macA.move("Trip/Note.md", to: "Home/Note.md")
        await macA.sync.reconcile(.notes)
        macA.transport.sendsOnly = { !Self.isFolder($0) }
        await macA.transport.sendChanges()
        await macB.sync()
        #expect(macB.read("Home/Note.md") == "note\n")
        macA.transport.sendsOnly = nil

        try await settle([macA, macB], on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n"], folders: ["Home", "Trip"])
    }

    /// A file moved into a new folder at a renamed one's old name, its own name then a folder's: B places the file before
    /// it makes either folder.
    @Test
    func aFileLeavingItsNameToAFolderGoesIntoTheNewFolderAtAnOldName() async throws {
        try macA.write("kept\n", "Home/Kept.md")
        try macA.write("plans\n", "Plans")
        await syncBoth()
        try macA.move("Home", to: "Trip")
        await syncBoth()

        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Home"), withIntermediateDirectories: false)
        try macA.move("Plans", to: "Home/Plans")
        try macA.write("new\n", "Plans/New.md")

        try await settle(
            [macA, macB], on: ["Trip/Kept.md": "kept\n", "Home/Plans": "plans\n", "Plans/New.md": "new\n"], folders: ["Home", "Plans", "Trip"]
        )
    }

    /// Compares `mac`, and sends the change of its item at `path` alone; the rest waits for its next send.
    func sendOnly(_ path: String, from mac: SyncTestMac) async throws {
        await mac.sync.reconcile(.notes)
        let id = try #require(mac.sync.store?.entries(in: .workspace(.notes)).first { $0.value.path == path }?.key)
        mac.transport.sendsOnly = { $0 == .save(id) }
        #expect(mac.transport.sendBatch())
        mac.transport.sendsOnly = nil
    }

    static func isFolder(_ change: SyncPendingChange) -> Bool {
        if case .save(let id) = change {
            return id.name.hasPrefix(SyncRecordID.folderPrefix)
        }
        return false
    }

    /// Syncs `macs` until each has the others' changes, and expects them all, and a Mac set up now, to hold `files` (and
    /// Welcome) and `folders`.
    func settle(_ macs: [SyncTestMac], on files: [String: String], folders: Set<String>) async throws {
        for _ in 0..<3 {
            for mac in macs {
                await mac.sync.reconcile(.notes)
                await mac.sync.syncAndWait()
            }
        }
        let new = SyncTestMac(cloud: cloud, name: "New Mac")
        defer { new.cleanUp() }
        await new.start()
        await new.sync()
        for mac in macs + [new] {
            #expect(mac.files() == files.merging(["Welcome.md": WelcomeTemplate.markdown]) { $1 }, "\(mac.name)")
            #expect(mac.folders() == folders, "\(mac.name)")
        }
    }
}
