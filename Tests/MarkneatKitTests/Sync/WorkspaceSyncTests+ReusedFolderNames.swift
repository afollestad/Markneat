import Foundation
import Testing

@testable import MarkneatKit

/// What's moved out of a renamed folder into another given its old name before iCloud has it elsewhere: its path is the
/// one last agreed, while other Macs take it along with the renamed folder. And what comes with a folder given that name.
extension WorkspaceSyncTests {
    /// Whether a compare sees the rename before the rest, as while offline, or all of it at once.
    @Test(arguments: [false, true])
    func whatsMovedBackIntoANewFolderOfARenamedOnesNameStaysThere(comparedBetween: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        if comparedBetween {
            await macA.sync.reconcile(.notes)
        }
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA], on: ["Home/Note.md": "note\n", "Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    /// Another folder is renamed to the old name, rather than a new one made.
    @Test
    func aNoteMovedBackIntoAFolderGivenARenamedOnesNameStaysThere() async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Trip", on: macA)
        try move("Work", to: "Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA],
            on: ["Home/Note.md": "note\n", "Home/Work.md": "work\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// A folder given a renamed one's name goes out with that one, and a note that came with it or not: B's rename of the
    /// note stands, whatever order they're saved in.
    @Test(arguments: [["Trip", "Home"], ["Home", "Trip"], ["Home", "Home/Work.md", "Trip"]])
    func aNoteInAFolderGivenARenamedOnesNameKeepsItsNewName(saved: [String]) async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Trip", on: macA)
        try move("Work", to: "Home", on: macA)
        try await send(saved, from: macA)
        await macB.sync()
        try macB.move("Home/Work.md", to: "Home/Renamed.md")
        await macB.sync()
        await fetchOnly(macA)
        try await settle(
            [macA, macB],
            on: ["Home/Renamed.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// The same with A cut off before it hears of the save, so its own folders tell it of that, in either order; or, having
    /// renamed the first again meanwhile, their versions from before that.
    @Test(arguments: [(true, "Trip"), (false, "Trip"), (false, "Voyage")])
    func aNoteInAFolderGivenARenamedOnesNameKeepsItsNewNameOnceTheReplyIsLost(renamedFirst: Bool, last: String) async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Trip", on: macA)
        try move("Work", to: "Home", on: macA)
        let transport = macA.transport
        transport.whileSending = { transport.delegate = nil }
        try await send(["Trip", "Home"], from: macA)
        transport.whileSending = nil
        transport.delegate = macA.sync
        if last != "Trip" {
            try move("Trip", to: last, on: macA)
        }
        await macB.sync()
        try macB.move("Home/Work.md", to: "Home/Renamed.md")
        await macB.sync()
        transport.ordersDelivery = { records in
            let renamed = records.filter { WorkspaceSync.path(of: $0) == "Trip" }
            let rest = records.filter { WorkspaceSync.path(of: $0) != "Trip" }
            return renamedFirst ? renamed + rest : rest + renamed
        }
        await fetchOnly(macA)
        transport.ordersDelivery = nil
        try await settle(
            [macA, macB],
            on: ["Home/Renamed.md": "work\n", last + "/Note.md": "note\n", last + "/Kept.md": "kept\n", last + "/Sub/Plan.md": "plan\n"],
            folders: ["Home", last, last + "/Sub"]
        )
    }

    /// The same for a folder put where other Macs still have one that goes back, in the same send.
    @Test
    func aNoteInAFolderPutWhereAnotherStillIsElsewhereKeepsItsNewName() async throws {
        try await writeHome()
        try macA.write("work\n", "Work/Work.md")
        await syncBoth()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        try move("Work", to: "Trip/Sub", on: macA)
        try await send(["Trip/Sub", "Home/Sub"], from: macA)
        await macB.sync()
        try macB.move("Trip/Sub/Work.md", to: "Trip/Sub/Renamed.md")
        await macB.sync()
        await fetchOnly(macA)
        try await settle(
            [macA, macB],
            on: ["Trip/Sub/Renamed.md": "work\n", "Trip/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Home/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Home/Sub", "Trip", "Trip/Sub"]
        )
    }

    /// The rename went out before the note was moved back, by itself or with the new folder.
    @Test(arguments: [false, true])
    func aNoteMovedBackOnceTheRenameWasSentStaysThere(withTheNewFolder: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        if withTheNewFolder {
            try makeEmptyFolder("Home", on: macA)
            await sendFolders(from: macA)
        } else {
            try await sendOnly("Trip", from: macA)
            try makeEmptyFolder("Home", on: macA)
        }
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA], on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// Both folders went out without the note, and A quit: what it owes is kept.
    @Test
    func aNoteMovedBackGoesOutAfterARelaunch() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        await macA.restart()
        try await settle(
            [macA, macB], on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    enum Edit: CaseIterable {
        /// Heard of before anything A moved goes out.
        case ahead
        /// Met as a conflict by the note itself.
        case meanwhile
        /// In the renamed folder, which B heard of without the note.
        case afterTheRename
    }

    @Test(arguments: Edit.allCases)
    func aNoteMovedBackAsAnotherMacEditsItStaysThere(_ edit: Edit) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        if edit != .ahead {
            await sendFolders(from: macA)
        }
        if edit == .afterTheRename {
            await macB.sync()
        }
        try macB.write("edited\n", edit == .afterTheRename ? "Trip/Note.md" : "Home/Note.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        if edit == .meanwhile {
            macA.transport.sendBatch()
        }
        try await settle(
            [macA, macB], on: ["Home/Note.md": "edited\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// B hears of the rename, then renames the note where it has it: A's own place for the note stands, its name included.
    @Test
    func aNoteMovedBackAsAnotherMacRenamesItStaysThere() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        try macB.move("Trip/Note.md", to: "Trip/Renamed.md")
        await macB.sync()
        try await settle(
            [macA, macB], on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// B deletes the note where A has it again, before anything A moved goes out.
    @Test
    func aNoteMovedBackGoesAsAnotherMacDeletesItAhead() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Home/Note.md"))
        await macB.sync()
        try await settle(
            [macA, macB], on: ["Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"], folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// B renames the folder too, to the same name or another, and A hears of that before its own goes out.
    @Test(arguments: ["Trip", "Away"])
    func aNoteMovedBackAsAnotherMacRenamesTheFolderStaysThere(name: String) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        try macB.move("Home", to: name)
        await macB.sync()
        try await settle(
            [macA, macB], on: ["Home/Note.md": "note\n", "Trip/Kept.md": "kept\n", "Trip/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Trip", "Trip/Sub"]
        )
    }

    /// B renames the folder A moves back and a note in it, before hearing of either move: A's own place for the folder stands,
    /// and B's name for the note.
    @Test(arguments: [false, true])
    func aFolderMovedBackAsAnotherMacRenamesItStaysThere(sentFirst: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        if sentFirst {
            await sendFolders(from: macA)
        }
        try macB.move("Home/Sub", to: "Home/Plans")
        try macB.move("Home/Plans/Plan.md", to: "Home/Plans/Goals.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try await settle(
            [macA, macB], on: ["Home/Sub/Goals.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    /// B renames a note in the folder A moved back once it hears of that: only the folder moved back, not the note.
    @Test
    func aNoteRenamedInAFolderMovedBackKeepsItsNewName() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await sendFolders(from: macA)
        await sendFolders(from: macA)
        await macB.sync()
        #expect(macB.read("Home/Sub/Plan.md") == "plan\n", "B has the folder back")
        try macB.move("Home/Sub/Plan.md", to: "Home/Sub/Goals.md")
        await macB.sync()
        try await settle(
            [macA, macB], on: ["Home/Sub/Goals.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    enum Change: CaseIterable {
        case edit, rename, folderRename, addition
    }

    /// B heard of the folder's rename, but not yet that a folder in it went back, and A hears of B's change before it sends
    /// that folder.
    @Test(arguments: Change.allCases)
    func aChangeInAFolderStillToGoBackGoesWithIt(_ change: Change) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        var expected = ["Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"]
        switch change {
        case .edit:
            try macB.write("edited\n", "Trip/Sub/Plan.md")
            expected["Home/Sub/Plan.md"] = "edited\n"
        case .rename:
            try macB.move("Trip/Sub/Plan.md", to: "Trip/Sub/Goals.md")
            expected["Home/Sub/Plan.md"] = nil
            expected["Home/Sub/Goals.md"] = "plan\n"
        case .folderRename:
            try macB.move("Trip/Sub", to: "Trip/Plans")
            try macB.move("Trip/Plans/Plan.md", to: "Trip/Plans/Goals.md")
            expected["Home/Sub/Plan.md"] = nil
            expected["Home/Sub/Goals.md"] = "plan\n"
        case .addition:
            try macB.write("new\n", "Trip/Sub/New.md")
            expected["Home/Sub/New.md"] = "new\n"
        }
        await macB.sync()
        await fetchOnly(macA)
        #expect(macA.folders() == ["Home", "Home/Sub", "Trip"], "Nothing makes the folder again where it was")
        try await settle([macA, macB], on: expected, folders: ["Home", "Home/Sub", "Trip"])
    }

    /// B deletes the renamed folder, with what A moved back out of it still inside there.
    @Test
    func whatsMovedBackOutlivesTheRenamedFoldersDeletion() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Trip"))
        await macB.sync()
        await fetchOnly(macA)
        // What A moved with the folder and hadn't sent outlives it too, as after any rename.
        try await settle(
            [macA, macB], on: ["Home/Note.md": "note\n", "Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    /// A renames the new folder too before what was moved back into it goes out, and B changes that where it still has it.
    @Test(arguments: [false, true])
    func whatsMovedBackStaysInTheNewFolderAsThatIsRenamed(sentFirst: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Note.md", to: "Home/Note.md", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        try await sendOnly("Trip", from: macA)
        try await sendOnly("Home", from: macA)
        try move("Home", to: "Office", on: macA)
        if sentFirst {
            try await sendOnly("Office", from: macA)
        }
        await macB.sync()
        try macB.write("edited\n", "Trip/Note.md")
        try macB.move("Trip/Sub", to: "Trip/Plans")
        await macB.sync()
        await fetchOnly(macA)
        try await settle(
            [macA, macB], on: ["Office/Note.md": "edited\n", "Office/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n"],
            folders: ["Office", "Office/Sub", "Trip"]
        )
    }

    /// B's version of the folder A moves back, renamed and named as it was again, arrives between A's sends.
    @Test
    func aFolderMovedBackAsAnotherMacSendsItAgainStaysThere() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        for name in ["Home/Plans", "Home/Sub"] {
            try macB.move(name == "Home/Sub" ? "Home/Plans" : "Home/Sub", to: name)
            await sendFolders(from: macB)
        }
        await sendFolders(from: macA)
        try await settle(
            [macA, macB], on: ["Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    /// B adds a note to the folder A moves back, before hearing of either move.
    @Test
    func aNoteAddedToAFolderMovedBackGoesInIt() async throws {
        try await writeHome()
        try macB.write("new\n", "Home/Sub/New.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await macA.sync()
        try await settle(
            [macB, macA], on: ["Home/Sub/New.md": "new\n", "Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    func writeHome() async throws {
        try macA.write("note\n", "Home/Note.md")
        try macA.write("kept\n", "Home/Kept.md")
        try macA.write("plan\n", "Home/Sub/Plan.md")
        await syncBoth()
    }

    func sendFolders(from mac: SyncTestMac) async {
        await mac.sync.reconcile(.notes)
        mac.transport.sendsOnly = Self.isFolder
        #expect(mac.transport.sendBatch())
        mac.transport.sendsOnly = nil
    }

    /// Sends the changes of what's at `paths` alone, in that order.
    func send(_ paths: [String], from mac: SyncTestMac) async throws {
        await mac.sync.reconcile(.notes)
        let entries = try #require(mac.sync.store?.entries(in: .workspace(.notes)))
        let changes = try paths.map { path in
            SyncPendingChange.save(try #require(entries.first { $0.value.path == path }?.key))
        }
        mac.transport.enqueue(changes)
        mac.transport.sendsOnly = changes.contains
        #expect(mac.transport.sendBatch())
        mac.transport.sendsOnly = nil
    }

    func fetchOnly(_ mac: SyncTestMac) async {
        mac.transport.sendsOnly = { _ in false }
        await mac.sync()
        mac.transport.sendsOnly = nil
    }

    /// Heard at once, as a move made in Markneat is.
    func move(_ path: String, to destination: String, on mac: SyncTestMac) throws {
        try mac.move(path, to: destination)
        mac.sync.itemMoved(from: mac.folder().appendingPathComponent(path), to: mac.folder().appendingPathComponent(destination))
    }

    func makeEmptyFolder(_ path: String, on mac: SyncTestMac) throws {
        try FileManager.default.createDirectory(at: mac.folder().appendingPathComponent(path), withIntermediateDirectories: false)
    }
}
