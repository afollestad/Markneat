import Foundation
import Testing

@testable import MarkneatKit

/// What becomes of shared notes as the account or the workspaces holding them change.
extension SharedNotesSyncTests {
    @Test(arguments: [AccountChoice.merge, .startFresh])
    func anotherAccountSigningInTrashesTheNotesTheLastOneTook(_ choice: AccountChoice) async throws {
        try await share(["Trip/Plan.md": "![Map](map.png)\n", "Trip/map.png": "map"], note: "Trip/Plan.md")
        let macP = try world.mac("Mac P")
        try macP.write("mine\n", "Mine.md")
        #expect(await world.settle())
        let other = world.server.cloud(for: "other")

        await macP.switchAccount(to: other)
        #expect(macP.sync.status == .accountChanged)
        await macP.sync.resolveAccountChange(choice)
        world.expectedTrash["Mac P"] = choice == .merge ? ["Plan.md", "map.png"] : ["Mine.md", "Plan.md", "Welcome.md", "map.png"]
        #expect(await world.settle())

        #expect(macP.claimedPaths().isEmpty)
        #expect(macP.read("Plan.md") == nil)
        #expect(other.files(in: .notes)["Plan.md"] == nil, "None goes up as the new account's own")
        #expect(other.files(in: .notes)["map.png"] == nil)
        let backup = try #require(macP.sync.backupDirectory)
        #expect(!FileManager.default.fileExists(atPath: backup.appendingPathComponent("Workspaces/Notes/Plan.md").path))
        #expect(macP.sync.issues == ["Notes shared with the iCloud account that last synced here were moved to the Trash."])
        #expect(world.server.cloud(for: "participant").records.keys.contains { $0.isPlacement }, "Its placements stay that account's")
        expectNoViolations()
    }

    @Test
    func comingBackToAnAccountBringsItsSharedNotesAgain() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let participant = macP.cloud
        await macP.switchAccount(to: world.server.cloud(for: "other"))
        await macP.sync.resolveAccountChange(.merge)
        #expect(await world.settle())

        await macP.switchAccount(to: participant)
        await macP.sync.resolveAccountChange(.merge)
        world.expectedTrash["Mac P"] = ["Plan.md", "map.png"]
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macP.read("Plan.md") == "![Map](map.png)\n")
        #expect(participant.files(in: .notes)["Plan.md"] == nil)
        expectNoViolations()
    }

    @Test
    func deletingAWorkspaceLeavesTheSharesInIt() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share(["Plan.md": "# Plan\n"]) { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])

        try macP.registry.delete(work.id)
        world.expectedTrash = ["Mac P": ["Work"], "Mac Q": ["Plan.md"]]
        #expect(await world.settle())

        #expect(!owner.participants.contains("participant"), "The share is left")
        #expect(macP.sync.placements.isEmpty)
        #expect(macQ.sync.placements.isEmpty)
        #expect(macQ.claimedPaths(in: work.id).isEmpty)
        #expect(macQ.read("Plan.md", in: work.id) == nil)
        expectNoViolations()
    }

    @Test
    func aWorkspaceThatStopsSyncingHandsItsSharedNotesToNotes() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        let root = try await share(["Trip/Plan.md": "![Map](Media/map.png)\n", "Trip/Media/map.png": "map"], note: "Trip/Plan.md") { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        try macP.write("mine\n", "Plan.md")
        #expect(await world.settle())
        #expect(macP.claimedPaths(in: work.id) == ["Plan.md", "Media/map.png"])

        // Gone from iCloud with no word of why, it stays on this Mac, no longer syncing.
        _ = macP.cloud.deleteZone(.workspace(work.id))
        #expect(await world.settle())

        #expect(macP.sync.detachedWorkspaces == [work.id])
        #expect(macP.files(in: work.id).isEmpty)
        #expect(macP.claimedPaths(in: work.id).isEmpty)
        #expect(macP.claimedPaths() == ["Plan/Plan.md", "Plan/Media/map.png"], "Beside the person's own Plan.md")
        #expect(macP.read("Plan/Media/map.png") == "map")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(macP.sync.placement(of: sharedRoot) == SharePlacement(workspace: .notes, folder: "Plan"))
        #expect(macP.cloud.files(in: .notes).keys.sorted() == ["Plan.md", "Welcome.md"])
        #expect(macP.sync.issues.contains("Notes shared with you in “Work” were moved to “Notes”, which syncs with iCloud."))
        expectNoViolations()
    }

    @Test
    func aFolderOfThePersonsOwnStaysWhenItsWorkspaceStopsSyncing() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        try FileManager.default.createDirectory(at: macP.folder(work.id).appendingPathComponent("Projects"), withIntermediateDirectories: true)
        #expect(await world.settle())
        try macP.move("Plan.md", to: "Projects/Plan.md", in: work.id)
        #expect(await world.settle())

        _ = macP.cloud.deleteZone(.workspace(work.id))
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(macP.folders(in: work.id) == ["Projects"])
        expectNoViolations()
    }

    @Test
    func sharedNotesInNotesGoToAnotherWorkspaceWhenNotesStopsSyncing() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())

        _ = macP.cloud.deleteZone(.workspace(.notes))
        #expect(await world.settle())

        #expect(macP.sync.detachedWorkspaces == [.notes])
        #expect(macP.claimedPaths(in: work.id) == ["Plan.md"])
        #expect(macP.read("Plan.md") == nil)
        expectNoViolations()
    }

    @Test
    func aMovedNoteIsRecordedBeforeTheFetchThatFollows() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        let root = try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        let shared = try #require(macP.sync.shared)
        macP.sync.store?.update { $0.detached.insert(work.id) }

        shared.relocateKeptApart()

        let saved = SyncBaseStore(directory: shared.directory, account: "participant")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(saved.state.placed[SyncRecordID.placement(of: sharedRoot).name]?.placement == SharePlacement(workspace: .notes, folder: ""))
        #expect(saved.entry(sharedRoot)?.path == "Plan.md")
    }
}
