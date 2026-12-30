import Foundation
import Testing

@testable import MarkneatKit

/// What's put in a folder and sent before hearing that another Mac renamed that folder and made another of its name: every
/// Mac has to have it in the renamed one, not only those that had it there as the rename came.
extension WorkspaceSyncTests {
    @Test
    func aFolderPutInARenamedFolderFollowsItEverywhere() async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        await sendFolders(from: macB)
        try move("Work", to: "Home/Work", on: macA)
        await sendFolders(from: macA)
        await macA.sync()
        await macB.sync()
        #expect(macB.folders() == ["Home", "Trip", "Trip/Sub", "Trip/Work"], "A sends it as it hears of both")
        try await settle(
            [macA, macB],
            on: ["Trip/Work/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub", "Trip/Work"]
        )
    }

    /// A sends the folder's note with it, so both are carried.
    @Test(arguments: [false, true])
    func aFolderPutInARenamedFolderTakesItsNotesAlong(isNew: Bool) async throws {
        try await writeHome()
        if !isNew {
            try macA.write("work\n", "Work/Work.md")
            await syncBoth()
        }
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        await sendFolders(from: macB)
        if isNew {
            try macA.write("work\n", "Home/Work/Work.md")
        } else {
            try move("Work", to: "Home/Work", on: macA)
        }
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macA.sync()
        try await settle(
            [macB, macA],
            on: ["Trip/Work/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub", "Trip/Work"]
        )
    }

    /// B renames the folder's own subfolder in the new `Home` before A sends either again.
    @Test
    func aSubfolderRenamedInAFolderPutInARenamedOneFollowsIt() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        await sendFolders(from: macB)
        try makeEmptyFolder("Home/Work", on: macA)
        try makeEmptyFolder("Home/Work/Old", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        try move("Home/Work/Old", to: "Home/Work/New", on: macB)
        await sendFolders(from: macB)
        try await settle(
            [macA, macB],
            on: ["Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub", "Trip/Work", "Trip/Work/New"]
        )
    }

    /// B edits the note in the new `Home` before A sends it again, or as A does.
    @Test(arguments: [false, true])
    func aNoteEditedInAFolderPutInARenamedOneFollowsIt(asASends: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        await sendFolders(from: macB)
        try macA.write("work\n", "Home/Work/Work.md")
        await macA.sync.reconcile(.notes)
        macA.transport.sendBatch()
        await macB.sync()
        if asASends {
            await fetchOnly(macA)
        }
        try macB.write("edited\n", "Home/Work/Work.md")
        try await sendOnly("Home/Work/Work.md", from: macB)
        macA.transport.sendBatch()
        try await settle(
            [macA, macB],
            on: ["Trip/Work/Work.md": "edited\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub", "Trip/Work"]
        )
    }

    /// A last saved the note, and holds B's version while the note has unsaved edits.
    @Test
    func aNoteMovedBackWhileItsEditedStaysWhereItWasMoved() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        await macB.sync.reconcile(.notes)
        try makeEmptyFolder("Home", on: macB)
        try move("Trip/Note.md", to: "Home/Note.md", on: macB)
        await macB.sync()
        macA.host.unsaved = Set(
            ["Home/Note.md", "Trip/Note.md"].map { macA.folder().appendingPathComponent($0).standardizedFileURL.path }
        )
        await macA.sync()
        macA.host.unsaved = []
        try await settle(
            [macA, macB],
            on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// B's move reaches iCloud after its folders, once A has queued the note to go out again.
    @Test
    func aNoteMovedBackAsItsSentAgainStaysWhereItWasMoved() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        await macB.sync.reconcile(.notes)
        try makeEmptyFolder("Home", on: macB)
        try move("Trip/Note.md", to: "Home/Note.md", on: macB)
        await sendFolders(from: macB)
        await fetchOnly(macA)
        #expect(macA.read("Trip/Note.md") == "note\n")
        try await sendOnly("Home/Note.md", from: macB)
        macA.transport.sendBatch()
        try await settle(
            [macA, macB],
            on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A quits once the note is sent, then hears of both folders at once, or of the new one later.
    @Test(arguments: [false, true], [false, true])
    func aNotePutInARenamedFolderFollowsItEverywhere(isNew: Bool, newFolderLater: Bool) async throws {
        try await writeHome()
        if !isNew {
            try macA.write("work\n", "Work.md")
            await syncBoth()
        }
        try move("Home", to: "Trip", on: macB)
        if !newFolderLater {
            try makeEmptyFolder("Home", on: macB)
            await sendFolders(from: macB)
        }
        if isNew {
            try macA.write("work\n", "Home/Work.md")
        } else {
            try move("Work.md", to: "Home/Work.md", on: macA)
        }
        try await sendOnly("Home/Work.md", from: macA)
        await macA.restart()
        if newFolderLater {
            await sendFolders(from: macB)
            await macA.sync()
            try makeEmptyFolder("Home", on: macB)
            await sendFolders(from: macB)
        }
        try await settle(
            [macA, macB],
            on: ["Trip/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// With no new folder at the old name, B's own send of the note from the renamed one is enough.
    @Test
    func aNotePutInARenamedFolderIsLeftToTheMacThatRenamedIt() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        try macA.write("work\n", "Home/Work.md")
        try await sendOnly("Home/Work.md", from: macA)
        await sendFolders(from: macB)
        let sent = cloud.recordLog.count
        await macA.sync()
        await macA.sync()
        #expect(cloud.recordLog.count == sent)
        try await settle(
            [macB, macA],
            on: ["Trip/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Trip", "Trip/Sub"]
        )
    }

    /// C, which had the note from A, leaves it to A.
    @Test
    func onlyTheMacThatSavedANoteInARenamedFolderSendsIt() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try await writeHome()
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        try macA.write("work\n", "Home/Work.md")
        try await sendOnly("Home/Work.md", from: macA)
        await macC.sync()
        await sendFolders(from: macB)
        let sent = cloud.recordLog.count
        await macC.sync()
        #expect(cloud.recordLog.count == sent)
        await macA.sync()
        #expect(cloud.recordLog.count > sent)
        try await settle(
            [macB, macC, macA],
            on: ["Trip/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A only edits the note, which C put there.
    @Test
    func aNoteEditedInARenamedFolderFollowsItEverywhere() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try await writeHome()
        await macC.sync()
        try move("Home", to: "Trip", on: macB)
        try makeEmptyFolder("Home", on: macB)
        try macC.write("work\n", "Home/Work.md")
        await macC.sync()
        await macA.sync()
        try macA.write("edited\n", "Home/Work.md")
        await macA.sync()
        await macC.sync()
        await sendFolders(from: macB)
        try await settle(
            [macC, macA, macB],
            on: ["Trip/Work.md": "edited\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A makes the new folder itself, or gives another its name, so no fetch brings one.
    @Test(arguments: [false, true])
    func aNotePutInARenamedFolderFollowsItThoughTheNewOneIsMadeHere(isNew: Bool) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try await writeHome()
        try makeEmptyFolder("Plans", on: macA)
        await syncBoth()
        await macC.sync()
        try move("Home", to: "Trip", on: macC)
        try macA.write("work\n", "Home/Work.md")
        try await sendOnly("Home/Work.md", from: macA)
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        await fetchOnly(macA)
        #expect(macA.read("Trip/Work.md") == "work\n")
        if isNew {
            try makeEmptyFolder("Home", on: macA)
        } else {
            try move("Plans", to: "Home", on: macA)
        }
        try await sendOnly("Home", from: macA)
        try await settle(
            [macB, macC, macA],
            on: ["Trip/Work.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: isNew ? ["Home", "Plans", "Trip", "Trip/Sub"] : ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A renames `Home`, gives `Work` that name and moves a note back into it, while B renames `Work`.
    @Test
    func aNotePutInAFolderBothMacsRenamedFollowsIt() async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Work", to: "Plans", on: macB)
        try move("Home", to: "Trip", on: macA)
        await macA.sync.reconcile(.notes)
        try move("Work", to: "Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA],
            on: ["Plans/Work.md": "work\n", "Plans/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Plans", "Trip", "Trip/Sub"]
        )
    }

    /// The send is cut after its first change. By depth, the new `Home` would go ahead of the one that left.
    @Test
    func aFolderTakingAMovedOnesPlaceGoesOutAfterIt() async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Work/Home", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Work/Home/Note.md", to: "Home/Note.md", on: macA)
        await macA.sync.reconcile(.notes)
        let first = try #require(macA.transport.pending.first(where: Self.isFolder))
        macA.transport.sendsOnly = { $0 == first }
        macA.transport.sendBatch()
        macA.transport.sendsOnly = nil
        await macB.sync()
        #expect(macB.folders() == ["Work", "Work/Home", "Work/Home/Sub"])
        try await settle(
            [macB, macA],
            on: ["Home/Note.md": "note\n", "Work/Work.md": "work\n", "Work/Home/Kept.md": "kept\n", "Work/Home/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Work", "Work/Home", "Work/Home/Sub"]
        )
    }
}
