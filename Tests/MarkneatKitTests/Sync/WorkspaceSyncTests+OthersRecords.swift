import Foundation
import Testing

@testable import MarkneatKit

/// What someone who can edit a shared note can't do to the workspace holding it, saving records under the note with a
/// client of their own.
extension WorkspaceSyncTests {
    private func participantSaves(_ record: SyncRecord, under root: SyncRecordID) {
        var record = record
        record.parent = root.name
        record.modifiedBy = .account("someone")
        cloud.plant(record)
    }

    private func theirWorkspaceRecord(in zone: SyncZone, schemaVersion: Int = SyncPayloads.schemaVersion) -> SyncRecord {
        SyncRecord(
            id: SyncRecordID(zone: zone, name: "theirs"), type: .workspace,
            payload: SyncPayloads.encode(SyncPayloads.Workspace(name: "Theirs")), schemaVersion: schemaVersion
        )
    }

    @Test(.timeLimit(.minutes(1)))
    func aPathAnotherPersonMakesHugeHoldsNothingUp() async throws {
        try macA.write("![](map.png)\n", "Plan.md")
        try macA.write("map", "map.png")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let map = try #require(cloud.fileID("map.png").flatMap(cloud.record))

        let file = SyncPayloads.File(path: String(repeating: "a/", count: 12_000) + "map.png", digest: SyncDigest.of(Data("map".utf8)), size: 3)
        participantSaves(SyncRecord(id: map.id, type: .file, payload: SyncPayloads.encode(file), content: map.content), under: root)
        try participantWrites("![](map.png) theirs\n", "Plan.md")
        await settle()

        #expect(macA.read("Plan.md") == "![](map.png) theirs\n")
        #expect(macA.read("map.png") == "map")
    }

    @Test
    func aWorkspaceRecordAnotherPersonSavesRenamesNothing() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        participantSaves(theirWorkspaceRecord(in: root.zone), under: root)
        await syncBoth()

        #expect(macA.registry.workspace(.notes)?.name == "Notes")
        #expect(macB.registry.workspace(.notes)?.name == "Notes")
    }

    @Test
    func aNewMacNamesAWorkspaceAsItsOwnerDidThoughAnotherPersonsRecordComesFirst() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("# Plan\n", "Plan.md", in: work.id)
        await macA.sync()
        let root = try #require(cloud.fileID("Plan.md", in: work.id))
        _ = try #require(cloud.share(root))
        let theirs = theirWorkspaceRecord(in: root.zone)
        participantSaves(theirs, under: root)

        macB.transport.ordersDelivery = { records in
            records.sorted { first, second in first.id == theirs.id && second.id != theirs.id }
        }
        await macB.sync()

        #expect(macB.registry.workspace(work.id)?.name == "Work")
        #expect(macB.files(in: work.id) == ["Plan.md": "# Plan\n"])
    }

    /// Their client may say it's a newer Markneat, whose changes a workspace otherwise waits to be updated for.
    @Test
    func aWorkspaceRecordAnotherPersonSavesFromANewerMarkneatStopsNoSyncing() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        participantSaves(theirWorkspaceRecord(in: root.zone, schemaVersion: SyncBaseStore.version + 1), under: root)
        await syncBoth()
        try macA.write("mine\n", "Mine.md")
        await syncBoth()

        #expect(macB.read("Mine.md") == "mine\n")
    }

    /// Theirs would first pass for the folder here, as the lower ID of two records for one does, then move it.
    @Test
    func folderRecordsAnotherPersonSavesMoveNoneOfMine() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("mine\n", "Home/Mine.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        await syncBoth()
        let before = macA.files()

        let id = SyncRecordID(zone: root.zone, name: SyncRecordID.folderPrefix + "00000000-0000-0000-0000-000000000000")
        for path in ["Home", "Elsewhere"] {
            participantSaves(SyncRecord(id: id, type: .folder, payload: SyncPayloads.encode(SyncPayloads.Folder(path: path))), under: root)
            await syncBoth()
        }

        #expect(macA.files() == before)
        #expect(macB.files() == before)
        #expect(cloud.folders(in: .notes).contains("Home"))
    }
}
