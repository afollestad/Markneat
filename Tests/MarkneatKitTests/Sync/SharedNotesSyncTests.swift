import Foundation
import Testing

@testable import MarkneatKit

/// A participant's Macs receiving notes another account shares.
@MainActor
@Suite(.serialized)
final class SharedNotesSyncTests {
    let world = SharingWorld()
    var owner: SyncTestCloud {
        world.owner
    }

    isolated deinit {
        world.cleanUp()
    }

    /// Owner Mac A writes `files` and shares the note at `note` with Mac P's account, which accepts; settled.
    @discardableResult
    func share(
        _ files: [String: String] = ["Plan.md": "# Plan\n"],
        note: String = "Plan.md",
        permission: SyncTestCloud.Permission = .readOnly,
        before accepting: (SyncTestMac, SyncRecordID) throws -> Void = { _, _ in }
    ) async throws -> SyncRecordID {
        let macA = world.macs.first { $0.name == "Mac A" }
        let owning = if let macA { macA } else { await world.addMac("Mac A", account: "owner") }
        if !world.macs.contains(where: { $0.name == "Mac P" }) {
            await world.addMac("Mac P", account: "participant")
        }
        for (path, text) in files {
            try owning.write(text, path)
        }
        #expect(await world.settle())
        let root = try #require(owner.fileID(note))
        let share = try #require(await owning.share(root, editor: owning.sync.sharingName))
        owner.invite("participant", to: share, permission: permission)
        try accepting(world.mac("Mac P"), root)
        owner.accept(share, by: "participant")
        #expect(await world.settle())
        return root
    }

    func expectNoViolations(_ comment: Comment? = nil) {
        let violations = SharingInvariants.check(world)
        #expect(violations.isEmpty, comment)
    }

    @Test
    func aNoteLandingOnAFileGoesInAFolderNamedAfterIt() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        try macP.write("Mine\n", "Plan.md")
        try await share(["Plan.md": "# Plan\n", "map.png": "map"])

        #expect(macP.read("Plan.md") == "Mine\n")
        #expect(macP.read("Plan/Plan.md") == "# Plan\n")
        #expect(macP.claimedPaths() == ["Plan/Plan.md"], "Only what the note embeds is in its share")
        #expect(macP.sync.placements.values.map(\.folder) == ["Plan"])
        expectNoViolations()
    }

    @Test
    func anotherMacOfTheAccountPutsTheNoteWhereTheFirstDid() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        let root = try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        // A Mac whose private fetch fails doesn't know yet where the account put the note.
        let macQ = await world.addMac("Mac Q", account: "participant") { $0.transport.failsFetch = true }
        await macQ.sync()
        #expect(macQ.claimedPaths().isEmpty)
        #expect(macQ.read("Plan.md") == nil)

        macQ.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])
        #expect(macQ.read("Plan.md", in: work.id) == "# Plan\n")
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(macQ.sync.placement(of: sharedRoot) == SharePlacement(workspace: work.id, folder: ""))
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func aMacThatSyncedBeforeWaitsForItsOwnFetchToPlaceANote(_ engineFetches: Bool) async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let macQ = await world.addMac("Mac Q", account: "participant")
        let work = try macP.registry.create(named: "Work")
        #expect(await world.settle())
        macQ.transport.failsFetch = true
        let root = try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        // Q fetched the share before P's placement reached it: as its own fetch failed, or as the engine fetched alone.
        if engineFetches {
            macQ.transport.failsFetch = false
            let macA = try world.mac("Mac A")
            try macA.write("# Plan 2\n", "Plan.md")
            await macA.sync()
            await macQ.sharedTransport?.fetchChanges()
        }
        #expect(macQ.claimedPaths().isEmpty)
        let sharedRoot = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: .notes), name: root.name)
        #expect(macQ.sync.placement(of: sharedRoot)?.workspace != .notes)

        macQ.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])
        expectNoViolations()
    }

    @Test
    func aChangeMadeHereSurvivesAWholeFetchOfTheSameVersion() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"], permission: .readWrite)
        let macP = try world.mac("Mac P")
        try macP.write("# Mine\n", "Plan.md")
        // Deleting another shared file asks for everything again.
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("map.png"))

        #expect(await world.settle())

        #expect(macP.read("map.png") == "map")
        #expect(macP.read("Plan.md") == "# Mine\n")
        #expect(macP.files().count == 3, "No conflict copy")
    }

    @Test
    func aNotePutBackBeforeItComesAgainStaysShared() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        let aside = macP.profile.applicationSupportDirectory.appendingPathComponent("Plan.md")
        try FileManager.default.moveItem(at: macP.folder().appendingPathComponent("Plan.md"), to: aside)
        await macP.sync.reconcile(.notes)
        try FileManager.default.moveItem(at: aside, to: macP.folder().appendingPathComponent("Plan.md"))

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md"])
        expectNoViolations()
    }

    @Test
    func aNoteSharedAgainGoesWhereThePersonChooses() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        try owner.stopSharing(#require(owner.record(root)?.shareName))
        world.expectedTrash["Mac P"] = ["Plan.md"]
        #expect(await world.settle())
        #expect(macP.sync.placements.isEmpty)
        let work = try macP.registry.create(named: "Work")

        let share = try #require(owner.share(root))
        owner.invite("participant", to: share, permission: .readOnly)
        macP.accept(root, of: owner, into: work.id)
        owner.accept(share, by: "participant")
        #expect(await world.settle())

        #expect(macP.claimedPaths(in: work.id) == ["Plan.md"])
        expectNoViolations()
    }

    @Test
    func unsavedEditsHoldTheOwnersChange() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        let note = macP.folder().appendingPathComponent("Plan.md").standardizedFileURL.path
        macP.host.unsaved.insert(note)
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(macP.sync.needsLocalSync, "Its save asks for a sync")

        macP.host.unsaved = []
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan 2\n")
        expectNoViolations()
    }

    @Test
    func theOwnersChangeHeldForUnsavedEditsComesAgainAfterACrash() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        macP.host.unsaved.insert(macP.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Plan\n")

        macP.host.unsaved = []
        try await macP.crash()
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Plan 2\n")
        expectNoViolations()
    }

    @Test
    func aChangeHeldAtAQuitComesAgainThoughAnotherAppliesAsSyncStarts() async throws {
        let macA = await world.addMac("Mac A", account: "owner")
        let macB = await world.addMac("Mac B", account: "owner")
        try macA.write("# Plan\n", "Plan.md")
        #expect(await world.settle())
        macB.host.unsaved.insert(macB.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
        try macA.write("# Plan 2\n", "Plan.md")
        #expect(await world.settle())
        #expect(macB.read("Plan.md") == "# Plan\n")

        macB.host.unsaved = []
        try macA.write("other\n", "Other.md")
        await macA.sync()
        await macB.restart(configuringShared: { shared in
            shared.beforeStarting = { await macB.transport.fetchOnItsOwn() }
        })
        #expect(await world.settle())
        #expect(macB.read("Plan.md") == "# Plan 2\n")
        expectNoViolations()
    }

    @Test
    func aChangeMadeHereStaysBesideTheOwnersVersion() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        try macP.write("# Mine\n", "Plan.md")
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        #expect(await world.settle())

        #expect(macP.read("Plan.md") == "# Plan 2\n")
        #expect(macP.read("Plan (Conflict from Mac P).md") == "# Mine\n")
        #expect(macP.cloud.fileID("Plan (Conflict from Mac P).md") != nil, "The copy is the participant's own")
        expectNoViolations()
    }

    @Test
    func aNoteDeletedInFinderComesBack() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("Plan.md"))
        try FileManager.default.removeItem(at: macP.folder().appendingPathComponent("map.png"))
        await macP.sync.reconcile(.notes)
        #expect(macP.sync.needsLocalSync, "Seeing it gone asks for a sync")

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(macP.read("map.png") == "map")
        #expect(macP.sync.issues == ["“Plan.md” is shared with you, so it comes back from iCloud. To remove it, choose Leave Shared Note."])
        expectNoViolations()
    }

    @Test
    func aMediumThatLeavesTheShareGoesToTheTrash() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map", "Other.md": "Other\n"])
        let macP = try world.mac("Mac P")
        let image = try #require(owner.fileID("map.png"))
        #expect(owner.record(image)?.parent == root.name)
        // The owner's Markneat never takes a medium out; a stale parent left elsewhere might.
        owner.setParent(of: image, to: nil)
        try world.mac("Mac A").write("# Plan\n", "Plan.md")
        world.expectedTrash["Mac P"] = ["map.png"]

        #expect(await world.settle())

        #expect(macP.read("map.png") == nil)
        #expect(macP.claimedPaths() == ["Plan.md"])
        expectNoViolations()
    }

    @Test
    func aMediumChangedHereStaysWhenItLeavesTheShare() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try macP.write("my map", "map.png")
        owner.setParent(of: try #require(owner.fileID("map.png")), to: nil)
        try world.mac("Mac A").write("# Plan\n", "Plan.md")

        #expect(await world.settle())

        #expect(macP.read("map.png") == "my map")
        #expect(macP.cloud.fileID("map.png") != nil, "It's the participant's own now")
        expectNoViolations()
    }

    @Test
    func oneOfTwoSharesFromAWorkspaceStops() async throws {
        let plan = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        try await share(["Trip.md": "# Trip\n"], note: "Trip.md")
        let macP = try world.mac("Mac P")
        #expect(macP.claimedPaths() == ["Plan.md", "map.png", "Trip.md"])

        try owner.stopSharing(#require(owner.record(plan)?.shareName))
        world.expectedTrash["Mac P"] = ["Plan.md", "map.png"]
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Trip.md"])
        #expect(macP.read("Trip.md") == "# Trip\n")
        expectNoViolations()
    }

    @Test
    func theOwnerRenamesTheNote() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try world.mac("Mac A").move("Plan.md", to: "Itinerary.md")

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Itinerary.md", "map.png"])
        #expect(macP.read("Itinerary.md") == "![Map](map.png)\n")
        #expect(macP.read("Plan.md") == nil)
        expectNoViolations()
    }

    @Test
    func aMediumTheOwnerTakesOutWhileHeldNeverLands() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"]) { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        let macQ = await world.addMac("Mac Q", account: "participant") { $0.transport.failsFetch = true }
        owner.setParent(of: try #require(owner.fileID("map.png")), to: nil)
        try world.mac("Mac A").write("# Plan\n", "Plan.md")
        await macQ.sync()
        world.expectedTrash["Mac P"] = ["map.png"]

        macQ.transport.failsFetch = false
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])
        #expect(macQ.read("map.png", in: work.id) == nil)
        expectNoViolations()
    }

    @Test
    func aRecordFromANewerMarkneatWaits() async throws {
        let root = try await share()
        let macP = try world.mac("Mac P")
        let file = SyncPayloads.File(path: "map.png", digest: "", size: 3)
        owner.plant(SyncRecord(
            id: SyncRecordID.make(.file, in: root.zone), type: .file, payload: SyncPayloads.encode(file),
            content: .inline(Data("map".utf8)), schemaVersion: SyncBaseStore.version + 1, parent: root.name
        ))

        await macP.sync()

        #expect(macP.read("map.png") == nil)
        #expect(macP.sync.shared?.store?.state.deferredAt == SyncBaseStore.version)
    }

    @Test
    func anOwnersRecordOutsideTheNotesFolderOrNotAFileIsIgnored() async throws {
        let root = try await share(["Trip/Plan.md": "![Map](Media/map.png)\n", "Trip/Media/map.png": "map"], note: "Trip/Plan.md")
        let macP = try world.mac("Mac P")
        let escaping = SyncPayloads.File(path: "Other/evil.md", digest: "", size: 4)
        owner.plant(SyncRecord(
            id: SyncRecordID.make(.file, in: root.zone), type: .file, payload: SyncPayloads.encode(escaping),
            content: .inline(Data("evil".utf8)), schemaVersion: SyncPayloads.sharedSchemaVersion, parent: root.name
        ))
        owner.plant(SyncRecord(
            id: SyncRecordID.make(.folder, in: root.zone), type: .folder, payload: SyncPayloads.encode(SyncPayloads.Folder(path: "Trip/Inside")),
            schemaVersion: SyncPayloads.sharedSchemaVersion, parent: root.name
        ))
        // A share holds one level: a medium's own children aren't the note's.
        let nested = SyncPayloads.File(path: "Trip/Media/nested.md", digest: "", size: 6)
        owner.plant(SyncRecord(
            id: SyncRecordID.make(.file, in: root.zone), type: .file, payload: SyncPayloads.encode(nested),
            content: .inline(Data("nested".utf8)), schemaVersion: SyncPayloads.sharedSchemaVersion,
            parent: try #require(owner.fileID("Trip/Media/map.png")).name
        ))

        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "Media/map.png"])
        #expect(!macP.files().keys.contains { $0.hasSuffix("evil.md") || $0.hasSuffix("nested.md") })
        #expect(!macP.folders().contains("Inside"))
        #expect(macP.sync.placements.count == 1)
    }

    @Test
    func whatTheEngineFetchesWhileWorkspacesDontSyncComesAgainOnceTheyDo() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        macP.settings.update { $0.syncsWorkspaces = false }
        await macP.sync.optionsChanged()
        try world.mac("Mac A").write("# Plan 2\n", "Plan.md")
        #expect(await world.settle())

        await macP.sharedTransport?.fetchChanges()
        #expect(macP.read("Plan.md") == "# Plan\n")
        #expect(!macP.sync.needsLocalSync, "A change here doesn't sync while workspaces don't")

        macP.settings.update { $0.syncsWorkspaces = true }
        await macP.sync.optionsChanged()
        #expect(await world.settle())
        #expect(macP.read("Plan.md") == "# Plan 2\n")
        expectNoViolations()
    }
}
