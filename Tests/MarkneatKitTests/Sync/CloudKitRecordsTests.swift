import CloudKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Records as CloudKit holds them, and what each send failure tells sync to do. No container is touched, so these run
/// without iCloud.
struct CloudKitRecordsTests {
    private let zone = SyncZone.workspace(.notes)

    @Test
    func aSmallFileTravelsInItsEncryptedFields() throws {
        let record = SyncRecord(
            id: SyncRecordID(zone: zone, name: "file-1"),
            type: .file,
            payload: Data(#"{"path":"Note.md"}"#.utf8),
            content: .inline(Data("# Note\n".utf8)),
            schemaVersion: 4,
            editedAt: Date(timeIntervalSince1970: 1_000)
        )

        let ckRecord = CloudKitRecords.ckRecord(record)
        let read = try #require(CloudKitRecords.syncRecord(ckRecord, staging: nil))

        #expect(ckRecord.recordType == "File")
        #expect(ckRecord.recordID.zoneID.zoneName == "workspace-notes")
        #expect(Set(ckRecord.encryptedValues.allKeys()) == ["payload", "content", "syncSchemaVersion", "editedAt"])
        #expect(ckRecord.allKeys().allSatisfy { ckRecord[$0] == nil }, "None readable as a plain field")
        #expect(read.id == record.id)
        #expect(read.type == .file)
        #expect(read.payload == record.payload)
        #expect(read.content == record.content)
        #expect(read.schemaVersion == 4)
        #expect(read.editedAt == record.editedAt)
        #expect(read.systemFields != nil)
    }

    @Test
    func aLargeFileTravelsAsAnAssetCopiedOnArrival() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("large", to: "outgoing")
        let record = SyncRecord(id: SyncRecordID(zone: zone, name: "file-2"), type: .file, payload: Data("{}".utf8), content: .file(file))

        let ckRecord = CloudKitRecords.ckRecord(record)
        let staging = folder.url.appendingPathComponent("Incoming")
        let read = try #require(CloudKitRecords.syncRecord(ckRecord, staging: staging))

        #expect(ckRecord.encryptedValues["content"] == nil)
        #expect((ckRecord["asset"] as? CKAsset)?.fileURL == file)
        guard case .file(let copy) = read.content else {
            Issue.record("Expected a staged file")
            return
        }
        #expect(copy.deletingLastPathComponent().standardizedFileURL == staging.standardizedFileURL)
        let copied = try contents(of: copy)
        #expect(copied == "large")
        #expect(CloudKitRecords.syncRecord(ckRecord, staging: nil)?.content == nil, "A record this Mac saved keeps its own asset")
    }

    @Test
    func aFileThatShrinksDropsItsAsset() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: "file-3")
        let file = try folder.write("x", to: "a")
        let large = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .file, payload: Data("{}".utf8), content: .file(file)))
        var small = SyncRecord(id: id, type: .file, payload: Data("{}".utf8), content: .inline(Data("x".utf8)))
        small.systemFields = CloudKitRecords.archive(large)

        let saved = CloudKitRecords.ckRecord(small)

        #expect(saved["asset"] == nil)
        #expect(saved.encryptedValues["content"] as? Data == Data("x".utf8))
    }

    @Test
    func anUnknownTypeReadsAsNewer() throws {
        let unknown = CKRecord(recordType: "Tag", recordID: CKRecord.ID(recordName: "x", zoneID: CloudKitRecords.zoneID(zone)))
        unknown.encryptedValues["payload"] = "{}"
        unknown.encryptedValues["syncSchemaVersion"] = 1

        let read = try #require(CloudKitRecords.syncRecord(unknown, staging: nil))
        #expect(read.schemaVersion == .max)
        let foreign = CKRecord(recordType: "File", recordID: CKRecord.ID(recordName: "x", zoneID: CKRecordZone.ID(zoneName: "other")))
        #expect(CloudKitRecords.syncRecord(foreign, staging: nil) == nil)
    }

    @Test
    func saveFailuresMapToWhatSyncDoesNext() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: SyncRecordID.workspaceName)
        let sent = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .workspace, payload: Data("{}".utf8)))
        let changed = CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: sent])
        func result(_ code: CKError.Code) -> SyncSendResult {
            CloudKitSendResults.saveFailure(of: id, sent, CKError(code), staging: folder.url)
        }

        guard case .conflict(let conflicted, let server) = CloudKitSendResults.saveFailure(of: id, sent, changed, staging: folder.url) else {
            Issue.record("Expected a conflict")
            return
        }
        #expect(conflicted == id)
        #expect(server.id == id)
        guard case .zoneMissing = result(.zoneNotFound), case .missingOnServer = result(.unknownItem),
              case .failed = result(.userDeletedZone), case .failed(_, let message) = result(.quotaExceeded) else {
            Issue.record("Expected a missing zone, a record missing on the server, and failures")
            return
        }
        #expect(message == "Your iCloud storage is full, so some changes stay on this Mac. Make room, then choose Sync Now.")
        let error = CKError(.internalError, userInfo: [NSLocalizedDescriptionKey: "payload: secret"])
        #expect(CloudKitRecords.describe(error) == "iCloud refused a change (error \(CKError.Code.internalError.rawValue)). Sync Now tries again.")
    }

    @Test
    func theProfileExpiryIsReadFromTheSignedPropertyList() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let expiry = Date(timeIntervalSince1970: 1_900_000_000)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["Name": "Markneat", "ExpirationDate": expiry], format: .xml, options: 0)
        let profile = folder.url.appendingPathComponent("embedded.provisionprofile")
        try (Data([0x30, 0x80, 0x06, 0x09]) + plist + Data([0xA0, 0x82, 0x00, 0x00])).write(to: profile)
        let garbage = try folder.write("no property list here", to: "garbage.provisionprofile")

        #expect(ProvisioningProfile.expirationDate(of: profile) == expiry)
        #expect(ProvisioningProfile.expirationDate(of: garbage) == nil)
        #expect(ProvisioningProfile.expirationDate(of: folder.url.appendingPathComponent("missing")) == nil)
    }
}

/// A fetch assembled from the engine's events: zones delivered only once complete, and whole only when nothing fell
/// short, since a whole fetch reads every zone it leaves out as deleted.
struct CloudKitFetchAssemblyTests {
    private let first = SyncZone.workspace(.notes)
    private let second = SyncZone.workspace(.make())

    @Test
    func aWholeFetchThatDeliversEveryZoneIsWhole() throws {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(first)
        fetch.name(second)
        fetch.state = Data("state".utf8)

        fetch.changed(record(in: first, "a"))
        let firstDelivered = fetch.finish(first, failed: false)
        fetch.begin(second)
        let secondDelivered = fetch.finish(second, failed: false)
        let outcome = fetch.finish()

        #expect(firstDelivered == nil, "Held for the end")
        #expect(secondDelivered == nil)

        #expect(outcome.zones.map(\.zone) == [first, second])
        #expect(outcome.zones.allSatisfy { $0.isWhole })
        #expect(outcome.zones.last?.changed == [], "A zone with nothing in it still arrives, so it isn't read as deleted")
        #expect(outcome.wasWhole)
        #expect(!outcome.lostChanges)
    }

    @Test
    func aWholeFetchDeliversTheLibraryFirst() {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(second)
        fetch.name(.library)
        fetch.begin(second)
        _ = fetch.finish(second, failed: false)
        fetch.begin(.library)
        _ = fetch.finish(.library, failed: false)
        let outcome = fetch.finish()

        #expect(outcome.zones.map(\.zone) == [.library, second])
    }

    @Test
    func aWholeFetchMissingAZoneIsntWhole() {
        var fetch = CloudKitFetchAssembly(isWhole: true)
        fetch.name(first)
        fetch.name(second)
        fetch.begin(first)
        _ = fetch.finish(first, failed: false)
        let outcome = fetch.finish()

        #expect(outcome == .init(zones: [], state: nil, wasWhole: false, lostChanges: true))
    }

    @Test
    func aFailedOrUnfinishedZoneIsLost() {
        var failed = CloudKitFetchAssembly(isWhole: false)
        failed.changed(record(in: first, "a"))
        var unfinished = CloudKitFetchAssembly(isWhole: false)
        unfinished.changed(record(in: first, "a"))

        let delivered = failed.finish(first, failed: true)
        let failedOutcome = failed.finish()
        let unfinishedOutcome = unfinished.finish()

        #expect(delivered == nil)
        #expect(failedOutcome.lostChanges)
        #expect(unfinishedOutcome.lostChanges)
    }

    @Test
    func theLatestWordOnARecordWins() throws {
        var fetch = CloudKitFetchAssembly(isWhole: false)
        fetch.changed(record(in: first, "a"))
        fetch.deleted(SyncRecordID(zone: first, name: "a"))
        fetch.deleted(SyncRecordID(zone: first, name: "b"))
        fetch.changed(record(in: first, "b"))

        let finished = fetch.finish(first, failed: false)
        let zone = try #require(finished)

        #expect(zone.changed.map(\.id.name) == ["b"])
        #expect(zone.deleted.map(\.name) == ["a"])
    }

    private func record(in zone: SyncZone, _ name: String) -> SyncRecord {
        SyncRecord(id: SyncRecordID(zone: zone, name: name), type: .file, payload: Data("{}".utf8))
    }
}
