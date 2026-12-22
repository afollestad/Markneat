import Foundation
import Testing

@testable import MarkneatKit

/// A participant's Mac whose shared store lost records.
extension SharedNotesSyncTests {
    @Test
    func damagedRecordsHoldClaimsUntilAWholeFetchFindsTheFilesInPlace() async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try damageSharedStore(of: macP)
        var duringPrivateFetch: [[SyncRecordID: SyncBaseStore.Entry]?] = []
        var duringSharedFetch: [[SyncRecordID: SyncBaseStore.Entry]?] = []

        await macP.restart { transport in
            transport.afterDelivering = { duringPrivateFetch.append(macP.sync.shared?.claims(in: .notes)) }
        } configuringShared: { transport in
            transport.afterDelivering = { duringSharedFetch.append(macP.sync.shared?.claims(in: .notes)) }
        }
        #expect(await world.settle())

        let beforeSharedFetch = try #require(duringPrivateFetch.first)
        #expect(beforeSharedFetch == nil, "Unknown before the shared side fetches")
        let zoneDelivered = try #require(duringSharedFetch.first)
        #expect(zoneDelivered == nil, "Still unknown once the zone is delivered, until the whole fetch ends")
        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md", "map.png"])
        expectNoViolations()
    }

    /// The store is loaded once for the notes' paths, then again to open it.
    @Test(arguments: [false, true])
    func damagedRecordsReadOfflineStayUnknownOnceTheAccountIsRead(relaunches: Bool) async throws {
        try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        try damageSharedStore(of: macP)
        macP.cloud.accountFailure = URLError(.notConnectedToInternet)
        await macP.restart()
        macP.cloud.accountFailure = nil
        if relaunches {
            await macP.restart()
        } else {
            await macP.sync.connect()
        }
        #expect(await world.settle())

        #expect(macP.cloud.fileID("Plan.md") == nil, "Not taken for the participant's own")
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md", "map.png"])
        expectNoViolations()
    }

    @Test
    func damagedRecordsStayUnknownWhileANoteWaitsForUnsavedEdits() async throws {
        try await share()
        let macP = try world.mac("Mac P")
        try damageSharedStore(of: macP)
        macP.host.unsaved.insert(macP.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)

        await macP.restart()
        #expect(await world.settle())
        #expect(macP.cloud.fileID("Plan.md") == nil, "Not taken for the participant's own")

        macP.host.unsaved = []
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md"])
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md"])
        expectNoViolations()
    }

    @Test
    func damagedRecordsBecomeKnownThoughANoteWaitsForAWorkspaceThatDoesntSyncHere() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        macQ.sync.store?.update { $0.deferred.insert(work.id) }
        world.expectedDeferrals["Mac Q"] = [work.id]
        try damageSharedStore(of: macQ)

        await macQ.restart()
        try macQ.write("# Mine\n", "Mine.md")
        #expect(await world.settle())

        #expect(macQ.cloud.fileID("Mine.md") != nil)
        #expect(!macQ.sync.needsLocalSync, "The note waiting for Work asks for no sync")
    }

    @Test
    func aNoteWaitingForItsWorkspaceSinceRecordsWereLostStaysSharedOnceItSyncs() async throws {
        let macP = await world.addMac("Mac P", account: "participant")
        let work = try macP.registry.create(named: "Work")
        try await share { macP, root in
            macP.accept(root, of: self.owner, into: work.id)
        }
        let macQ = await world.addMac("Mac Q", account: "participant")
        #expect(await world.settle())
        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])
        macQ.sync.store?.update { state in
            state.deferred.insert(work.id)
            state.deferredAt = SyncBaseStore.version
        }
        macQ.sync.store?.save()
        world.expectedDeferrals["Mac Q"] = [work.id]
        try damageSharedStore(of: macQ)
        await macQ.restart()
        #expect(await world.settle())

        // Updated, Q takes Work's changes again.
        macQ.sync.store?.update { $0.deferredAt = SyncBaseStore.version - 1 }
        macQ.sync.store?.save()
        world.expectedDeferrals["Mac Q"] = nil
        await macQ.restart()
        #expect(await world.settle())

        #expect(macQ.claimedPaths(in: work.id) == ["Plan.md"])
        #expect(Set(macQ.files(in: work.id).keys) == ["Plan.md"])
        expectNoViolations()
    }

    @Test
    func damagedRecordsStayUnknownAfterAWholeFetchThatLeftAZoneUnapplied() async throws {
        try await share()
        let macA = try world.mac("Mac A")
        let trips = try macA.registry.create(named: "Trips")
        try macA.write("# Trip\n", "Trip.md", in: trips.id)
        #expect(await world.settle())
        let root = try #require(owner.fileID("Trip.md", in: trips.id))
        let share = try #require(owner.share(root))
        owner.invite("participant", to: share, permission: .readOnly)
        owner.accept(share, by: "participant")
        #expect(await world.settle())
        let macP = try world.mac("Mac P")
        try damageSharedStore(of: macP)

        // Off after the first of the two zones arrives, and on again before the whole fetch ends.
        var delivered = 0
        await macP.restart { _ in } configuringShared: { transport in
            transport.afterDelivering = {
                delivered += 1
                macP.settings.update { $0.syncsWorkspaces = delivered != 1 }
            }
        }
        macP.sharedTransport?.afterDelivering = nil
        #expect(await world.settle())

        #expect(macP.cloud.fileID("Plan.md") == nil, "Not taken for the participant's own")
        #expect(macP.cloud.fileID("Trip.md") == nil, "Not taken for the participant's own")
        #expect(macP.claimedPaths() == ["Plan.md", "Trip.md"])
        expectNoViolations()
    }

    @Test
    func damagedRecordsStayUnknownWhileARecordWaitsForANewerMarkneat() async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let map = try #require(owner.fileID("map.png"))
        func plantMap(at version: Int) {
            let file = SyncPayloads.File(path: "map.png", digest: "", size: 3)
            owner.plant(SyncRecord(
                id: map, type: .file, payload: SyncPayloads.encode(file), content: .inline(Data("map".utf8)),
                schemaVersion: version, parent: root.name
            ))
        }
        let work = try macP.registry.create(named: "Work")
        plantMap(at: SyncBaseStore.version + 1)
        // The owner's own Mac reads the newer record as from a newer Markneat too.
        world.expectedDeferrals["Mac A"] = [.notes]
        try damageSharedStore(of: macP)
        await macP.restart()
        #expect(await world.settle())
        #expect(macP.cloud.fileID("map.png") == nil, "Not taken for the participant's own")
        #expect(macP.sync.shared?.claims(in: work.id) != nil, "Known where the newer record can't have a file")

        // Updated, P reads the record.
        plantMap(at: SyncBaseStore.version)
        macP.sync.shared?.store?.update { $0.deferredAt = SyncBaseStore.version - 1 }
        macP.sync.shared?.store?.save()
        await macP.restart()
        #expect(await world.settle())

        #expect(macP.claimedPaths() == ["Plan.md", "map.png"])
        #expect(Set(macP.files().keys) == ["Welcome.md", "Plan.md", "map.png"])
        expectNoViolations()
    }

    @Test(arguments: [false, true])
    func damagedRecordsBecomeKnownOnceARecordFromANewerMarkneatIsDeleted(foundByAWholeFetch: Bool) async throws {
        let root = try await share(["Plan.md": "![Map](map.png)\n", "map.png": "map"])
        let macP = try world.mac("Mac P")
        let map = try #require(owner.fileID("map.png"))
        let file = SyncPayloads.File(path: "map.png", digest: "", size: 3)
        owner.plant(SyncRecord(
            id: map, type: .file, payload: SyncPayloads.encode(file), content: .inline(Data("map".utf8)),
            schemaVersion: SyncBaseStore.version + 1, parent: root.name
        ))
        world.expectedDeferrals["Mac A"] = [.notes]
        try damageSharedStore(of: macP)
        await macP.restart()
        #expect(await world.settle())
        #expect(macP.sync.shared?.claims(in: .notes) == nil)

        _ = owner.delete(map)
        if foundByAWholeFetch {
            macP.sync.shared?.requestRefetch()
        }
        #expect(await world.settle())

        #expect(macP.sync.shared?.claims(in: .notes) != nil, "Known without a relaunch")
        #expect(macP.sync.shared?.store?.state.recordsLost == false)
    }

    private func damageSharedStore(of mac: SyncTestMac) throws {
        let store = try #require(mac.sync.shared).directory
            .appendingPathComponent(SyncBaseStore.folderName(for: "participant"), isDirectory: true)
        try Data("{".utf8).write(to: store.appendingPathComponent("state.json"))
    }
}
