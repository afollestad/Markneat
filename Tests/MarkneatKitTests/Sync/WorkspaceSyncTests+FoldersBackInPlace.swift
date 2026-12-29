import Foundation
import Testing

@testable import MarkneatKit

/// A folder back where it was, once other Macs have taken what it holds along and back with it.
extension WorkspaceSyncTests {
    /// B undoes the rename itself, before what the folder holds went out from A.
    @Test
    func whatAnotherMacDidInAFolderItRenamedBackStands() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try await sendOnly("Trip", from: macA)
        await macB.sync()
        try macB.move("Trip", to: "Home")
        try macB.move("Home/Note.md", to: "Home/Renamed.md")
        try macB.move("Home/Sub", to: "Home/Plans")
        await macB.sync()
        await fetchOnly(macA)
        try await settle(
            [macA, macB], on: ["Home/Renamed.md": "note\n", "Home/Kept.md": "kept\n", "Home/Plans/Plan.md": "plan\n"],
            folders: ["Home", "Home/Plans"]
        )
    }

    /// B renames the folder and a note in it long after the folder went back, with or without the rename having been undone.
    @Test(arguments: [false, true])
    func aFolderThatWentBackIsRenamedWithWhatItHolds(undone: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        if undone {
            try await sendOnly("Trip", from: macA)
            try move("Trip", to: "Home", on: macA)
        } else {
            try makeEmptyFolder("Home", on: macA)
            try move("Trip/Sub", to: "Home/Sub", on: macA)
        }
        await syncBoth()
        await syncBoth()
        let sent = cloud.recordLog.count
        try macB.move("Home/Sub", to: "Home/Plans")
        try macB.move("Home/Plans/Plan.md", to: "Home/Plans/Goals.md")
        await macB.sync()
        await macA.sync()
        #expect(cloud.recordLog.dropFirst(sent).count == 2, "Only what B renamed goes out")
        let top = undone ? "Home" : "Trip"
        try await settle(
            [macA, macB], on: ["Home/Plans/Goals.md": "plan\n", top + "/Kept.md": "kept\n", top + "/Note.md": "note\n"],
            folders: undone ? ["Home", "Home/Plans"] : ["Home", "Home/Plans", "Trip"]
        )
    }

    /// Other Macs take what a folder holds along and back with it, so none of it goes out, and B's rename of a note in it
    /// stands, made before or after it hears of the undo.
    @Test(arguments: [false, true])
    func aFolderRenameUndoneOnceSentSendsOnlyTheFolder(heardFirst: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try await sendOnly("Trip", from: macA)
        await macB.sync()
        try move("Trip", to: "Home", on: macA)
        if heardFirst {
            let sent = cloud.recordLog.count
            await macA.sync()
            #expect(cloud.recordLog.dropFirst(sent).count == 1)
            await macB.sync()
        }
        let folder = heardFirst ? "Home" : "Trip"
        try macB.move(folder + "/Note.md", to: folder + "/Renamed.md")
        await macB.sync()
        try await settle(
            [macA, macB], on: ["Home/Renamed.md": "note\n", "Home/Kept.md": "kept\n", "Home/Sub/Plan.md": "plan\n"],
            folders: ["Home", "Home/Sub"]
        )
    }

    /// B hasn't heard of the undo, which moved nothing back by itself, so what B did meanwhile stands.
    @Test
    func whatAnotherMacDidInAFolderWhoseRenameWasUndoneStands() async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        try await sendOnly("Trip", from: macA)
        await macB.sync()
        try move("Trip", to: "Home", on: macA)
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Trip/Note.md"))
        try macB.move("Trip/Sub", to: "Trip/Plans")
        try macB.move("Trip/Plans/Plan.md", to: "Trip/Plans/Goals.md")
        await macB.sync()
        await fetchOnly(macA)
        try await settle(
            [macA, macB], on: ["Home/Kept.md": "kept\n", "Home/Plans/Goals.md": "plan\n"], folders: ["Home", "Home/Plans"]
        )
    }

    /// B adds a note to the folder where it had it, before hearing that it went back, which every other Mac has,
    /// whichever takes the note first.
    @Test(arguments: [[0, 1, 2], [1, 0, 2]])
    func aNoteAddedToAFolderThatWentBackFollowsIt(order: [Int]) async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try await writeHome()
        await macC.sync()
        try move("Home", to: "Trip", on: macA)
        try makeEmptyFolder("Home", on: macA)
        try move("Trip/Sub", to: "Home/Sub", on: macA)
        await sendFolders(from: macA)
        await macB.sync()
        await macC.sync()
        await macA.sync()
        await macC.sync()
        try macB.write("new\n", "Trip/Sub/New.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        try await settle(
            order.map { [macA, macC, macB][$0] },
            on: ["Home/Sub/New.md": "new\n", "Home/Sub/Plan.md": "plan\n", "Trip/Kept.md": "kept\n", "Trip/Note.md": "note\n"],
            folders: ["Home", "Home/Sub", "Trip"]
        )
    }

    /// B edits or renames a note where it still has the folder, before hearing that it went back: the note's own version is
    /// from before all of it, so nothing says B knew.
    @Test(arguments: [false, true], [false, true])
    func aChangeInAFolderThatWentBackGoesWithIt(undone: Bool, renamed: Bool) async throws {
        try await writeHome()
        try move("Home", to: "Trip", on: macA)
        if undone {
            try await sendOnly("Trip", from: macA)
            await macB.sync()
            try move("Trip", to: "Home", on: macA)
        } else {
            try makeEmptyFolder("Home", on: macA)
            try move("Trip/Sub", to: "Home/Sub", on: macA)
            await sendFolders(from: macA)
            await macB.sync()
        }
        await sendFolders(from: macA)
        if renamed {
            try macB.move("Trip/Sub/Plan.md", to: "Trip/Sub/Goals.md")
        } else {
            try macB.write("edited\n", "Trip/Sub/Plan.md")
        }
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        let (top, plan) = (undone ? "Home" : "Trip", renamed ? "Home/Sub/Goals.md" : "Home/Sub/Plan.md")
        try await settle(
            [macA, macB], on: [plan: renamed ? "plan\n" : "edited\n", top + "/Kept.md": "kept\n", top + "/Note.md": "note\n"],
            folders: undone ? ["Home", "Home/Sub"] : ["Home", "Home/Sub", "Trip"]
        )
    }
}
