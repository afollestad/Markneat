import CloudKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A shared note's records, its share, and what another person's zone refuses.
extension CloudKitRecordsTests {
    @Test
    func aShareIsNoneOfSyncsRecords() {
        let root = CKRecord(recordType: "File", recordID: CloudKitRecords.recordID(SyncRecordID(zone: zone, name: "file-1")))

        #expect(CloudKitRecords.syncRecord(CKShare(rootRecord: root), scope: .private, staging: nil) == nil)
        #expect(CloudKitRecords.syncRecord(root, scope: .private, staging: nil) != nil)
    }

    @Test
    func aSharedNoteAndItsMediaReadAndSendTheirShare() throws {
        let root = CKRecord(recordType: "File", recordID: CloudKitRecords.recordID(SyncRecordID(zone: zone, name: "file-note")))
        let share = CKShare(rootRecord: root)
        let image = SyncRecord(id: SyncRecordID(zone: zone, name: "file-image"), type: .file, payload: Data("{}".utf8), parent: "file-note")

        let sent = CloudKitRecords.ckRecord(image)
        let read = try #require(CloudKitRecords.syncRecord(sent, scope: .private, staging: nil))
        let note = try #require(CloudKitRecords.syncRecord(root, scope: .private, staging: nil))

        #expect(sent.parent?.recordID == root.recordID)
        #expect(sent.parent?.action == CKRecord.ReferenceAction.none)
        #expect(read.parent == "file-note")
        #expect(read.shareName == nil)
        #expect(note.shareName == share.recordID.recordName)
        #expect(note.parent == nil)
        var resent = read
        #expect(CloudKitRecords.ckRecord(resent).parent?.recordID == root.recordID, "The parent read back goes out again")
        resent.parent = nil
        #expect(CloudKitRecords.ckRecord(resent).parent == nil)
        #expect(CloudKitRecords.ckRecord(note).share?.recordID == share.recordID)
    }

    @Test
    func aShareReadsAsHowThisAccountTakesPart() throws {
        let root = CKRecord(recordType: "File", recordID: CloudKitRecords.recordID(SyncRecordID(zone: zone, name: "file-note")))
        let share = CKShare(rootRecord: root)
        share[CKShare.SystemFieldKey.title] = "Plan"

        let owned = try #require(CloudKitRecords.shareInfo(share, scope: .private))
        #expect(owned.id == SyncRecordID(zone: zone, name: share.recordID.recordName))
        #expect(owned.access == .init(isOwner: true, permission: .readWrite, canInvite: true))
        #expect(owned.participantCount == 0, "The owner isn't counted")
        #expect(owned.title == "Plan")
        #expect(!owned.byLink)
        #expect(owned.ownerName == nil, "A blank name reads as none")
        #expect(owned.userName == nil)

        share.publicPermission = .readOnly
        #expect(CloudKitRecords.shareInfo(share, scope: .private)?.byLink == true)
        // With its one participant no longer the owner, the share has none, and `shareInfo` would trap reading `owner`.
        let current = try #require(share.currentUserParticipant)
        current.role = .privateUser
        current.permission = .readOnly
        #expect(CloudKitRecords.access(of: current) == .init(isOwner: false, permission: .readOnly, canInvite: false))
        current.role = .administrator
        current.permission = .readWrite
        #expect(CloudKitRecords.access(of: current) == .init(isOwner: false, permission: .readWrite, canInvite: true))
    }

    @Test(arguments: [
        (CKShare.ParticipantRole.owner, CKShare.ParticipantAcceptanceStatus.accepted, true, false),
        (.privateUser, .accepted, true, true),
        (.privateUser, .accepted, false, true),
        (.privateUser, .pending, true, true),
        (.privateUser, .pending, false, false),
        (.administrator, .removed, true, false)
    ])
    func aShareCountsPeopleNotItsOwnerOrUnclaimedLinks(
        role: CKShare.ParticipantRole, status: CKShare.ParticipantAcceptanceStatus, isNamed: Bool, counts: Bool
    ) {
        #expect(CloudKitRecords.isPerson(role, status, isNamed: isNamed) == counts)
    }

    @Test
    func onlyAnotherPersonsNoteRefusesForPermission() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: "file-1")
        let sent = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .file, payload: Data("{}".utf8)))
        let error = CKError(.permissionFailure)

        guard case .permissionDenied(id) = CloudKitSendResults.saveFailure(of: id, sent, error, scope: .shared, staging: folder.url),
              case .failed(id, _, offline: false) = CloudKitSendResults.saveFailure(of: id, sent, error, scope: .private, staging: folder.url) else {
            Issue.record("Expected a refusal only in the shared database")
            return
        }
    }

    @Test
    func aFullQuotaInTheSharedDatabaseIsTheOwners() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let id = SyncRecordID(zone: zone, name: "file-1")
        let sent = CloudKitRecords.ckRecord(SyncRecord(id: id, type: .file, payload: Data("{}".utf8)))
        let error = CKError(.quotaExceeded)

        guard case .failed(id, let shared, _) = CloudKitSendResults.saveFailure(of: id, sent, error, scope: .shared, staging: folder.url),
              case .failed(id, let own, _) = CloudKitSendResults.saveFailure(of: id, sent, error, scope: .private, staging: folder.url) else {
            Issue.record("Expected failures")
            return
        }
        #expect(shared.contains("someone who shared a note with you"))
        #expect(own.hasPrefix("Your iCloud storage is full"))
    }
}
