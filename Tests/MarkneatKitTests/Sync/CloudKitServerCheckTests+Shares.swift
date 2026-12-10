import CloudKit
import Foundation
import Testing

@testable import MarkneatKit

/// What the check reads of shares, which change apart from the records sync agreed on.
extension CloudKitServerCheckTests {
    @Test
    func aZonesSharesAreReadApartFromItsRecords() {
        let notes = SyncZone.workspace(.notes)
        let collector = CloudKitZoneCollector(zones: [notes], scope: .private)
        collector.changed(CloudKitRecords.recordID(SyncRecordID(zone: notes, name: "a")), .success(("File", "1")))
        collector.changed(CloudKitRecords.recordID(SyncRecordID(zone: notes, name: "share-1")), .success((CKRecord.SystemType.share, "1")))
        collector.changed(CloudKitRecords.recordID(SyncRecordID(zone: notes, name: "share-2")), .success((CKRecord.SystemType.share, "1")))
        collector.deleted(CloudKitRecords.recordID(SyncRecordID(zone: notes, name: "share-2")), type: CKRecord.SystemType.share)
        collector.finished(CloudKitRecords.zoneID(notes), .success(Data([7])))

        let versions = collector.results()[0].versions
        #expect(versions.changed.map(\.id.name) == ["a"])
        #expect(versions.deleted.isEmpty)
        #expect(versions.sharesChanged.map(\.name) == ["share-1"])
        #expect(versions.sharesDeleted.map(\.name) == ["share-2"])
    }

    @Test
    func aZonesSharesArriveWithItsChangesOrHoldItBack() throws {
        let notes = SyncZone.workspace(.notes)
        let changed = SyncRecordID(zone: notes, name: "share-1")
        let gone = SyncRecordID(zone: notes, name: "share-2")
        let ended = SyncRecordID(zone: notes, name: "share-3")
        let info = SyncShareInfo(id: changed, access: .init(isOwner: true, permission: .readWrite, canInvite: true), participantCount: 2)
        let read = CloudKitServerCheck.Read(
            zones: [CloudKitServerCheck.ZoneVersions(zone: notes, sharesChanged: [changed, gone], sharesDeleted: [ended], token: Data([1]))],
            database: Data([9])
        )
        let shares: [SyncRecordID: Result<SyncShareInfo?, any Error>] = [
            changed: .success(info),
            gone: CloudKitServerCheck.shareResult(.failure(CKError(.unknownItem)), scope: .private)
        ]

        let changes = CloudKitServerCheck.changes(read, fetched: [:], shares: shares)
        let zone = try #require(changes.zones.first)
        let expected: [SyncRecordID: SyncShareInfo?] = [changed: info, gone: nil, ended: nil]
        #expect(zone.shares == expected)
        #expect(changes.database == Data([9]))

        var failing = shares
        failing[changed] = .failure(CKError(.networkFailure))
        let held = CloudKitServerCheck.changes(read, fetched: [:], shares: failing)
        #expect(held.zones.isEmpty)
        #expect((held.error as? CKError)?.code == .networkFailure)
        #expect(held.database == nil)
    }
}
