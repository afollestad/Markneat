import CloudKit
import Foundation

/// How a `SyncRecord` maps onto a `CKRecord`: every field an encrypted value under a fixed name, so CloudKit's plaintext
/// schema holds only these names, record types, and IDs. A file too large to travel inside its record goes as an asset,
/// which CloudKit encrypts on its own. Without Advanced Data Protection, Apple may hold the keys to both.
///
/// Field names are permanent once deployed to Production, which can never lose one: add new ones rather than renaming
/// these, and never derive one from a variable or ID.
enum CloudKitRecords {
    static let payloadField = "payload"
    static let contentField = "content"
    static let assetField = "asset"
    static let schemaVersionField = "syncSchemaVersion"
    static let editedAtField = "editedAt"

    /// The largest record the server takes, assets aside.
    static let recordByteLimit = 1_000_000
    /// What a batch may carry, and how many records the server check fetches in one operation: under the server's
    /// limits of 250 records a batch the engine sends (`CKSyncEngine`'s documentation), 400 items an operation
    /// (`CKError.limitExceeded`'s), and 2 MB a request, since an estimate is all a batch can go by before the fields are
    /// encrypted. Assets upload apart from the request.
    static let batchItemLimit = 200
    static let batchByteLimit = 1_500_000
    /// What a deletion counts for in a batch: its record's ID alone.
    static let deletionSize = 256

    /// About how many bytes `record` sends: its payload and inline content, and room for its ID, system fields, and
    /// encryption.
    static func estimatedSize(_ record: CKRecord) -> Int {
        let values = record.encryptedValues
        let payload = (values[payloadField] as? String)?.utf8.count ?? 0
        let content = (values[contentField] as? Data)?.count ?? 0
        return payload + content + 1_024
    }

    /// What `record` counts for in a batch: its estimated size and its asset's, so a large file goes out alone rather
    /// than with two hundred others in one request.
    static func batchCost(_ record: CKRecord) -> Int {
        let asset = (record[assetField] as? CKAsset)?.fileURL.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
        return estimatedSize(record) + asset
    }

    static func zoneID(_ zone: SyncZone) -> CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zone.name, ownerName: zone.owner ?? CKCurrentUserDefaultName)
    }

    static func recordID(_ id: SyncRecordID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.name, zoneID: zoneID(id.zone))
    }

    /// The zone `id` names in the database of `scope`, or `nil` for one Markneat never writes, which is ignored rather than
    /// acted on. Only the shared database's zones are told apart by owner: the private database's are all this account's,
    /// whatever owner a zone ID names.
    static func zone(_ id: CKRecordZone.ID, scope: CKDatabase.Scope) -> SyncZone? {
        scope == .shared ? SyncZone(name: id.zoneName, sharedBy: id.ownerName) : SyncZone(name: id.zoneName)
    }

    /// The record `id` names, or `nil` for one Markneat never writes, in its zone (`zone(_:scope:)`) or by its name.
    static func syncID(_ id: CKRecord.ID, scope: CKDatabase.Scope) -> SyncRecordID? {
        guard SyncRecordID.isValidName(id.recordName) else {
            return nil
        }
        return zone(id.zoneID, scope: scope).map { SyncRecordID(zone: $0, name: id.recordName) }
    }

    /// A zone's deletion as sync reads it. Only this account's own data can be purged or reset: another person doing so
    /// to theirs ends what they shared, as deleting the zone does.
    static func zoneDeletion(
        _ id: CKRecordZone.ID,
        reason: CKDatabase.DatabaseChange.Deletion.Reason,
        scope: CKDatabase.Scope
    ) -> (SyncZone, SyncZoneDeletionReason)? {
        zone(id, scope: scope).map { ($0, scope == .shared ? .deleted : CloudKitSendResults.reason(reason)) }
    }

    /// The record to save: the server's last version when this Mac knows it (`systemFields`), so the save is checked
    /// against it, with this Mac's fields set over it.
    static func ckRecord(_ record: SyncRecord) -> CKRecord {
        let ckRecord = record.systemFields.flatMap(unarchive)
            ?? CKRecord(recordType: record.type.rawValue, recordID: recordID(record.id))
        let values = ckRecord.encryptedValues
        if !record.payload.isEmpty {
            values[payloadField] = String(bytes: record.payload, encoding: .utf8) ?? "{}"
        }
        switch record.content {
        case .inline(let data):
            values[contentField] = data
            ckRecord[assetField] = nil
        case .file(let url):
            values[contentField] = nil
            ckRecord[assetField] = CKAsset(fileURL: url)
        case nil:
            break
        }
        values[schemaVersionField] = record.schemaVersion
        values[editedAtField] = record.editedAt
        let parent = record.parent.map { CKRecord.Reference(recordID: CKRecord.ID(recordName: $0, zoneID: ckRecord.recordID.zoneID), action: .none) }
        // Set only when it changes, so a record outside any share saves as it always has.
        if ckRecord.parent?.recordID != parent?.recordID {
            ckRecord.parent = parent
        }
        return ckRecord
    }

    /// Whether `recordType` is CloudKit's share record, which a shared note's zone holds beside Markneat's own. It says
    /// who sees the note, not what the workspace holds: read as one of its records, its unknown type would hold the
    /// workspace back on every Mac, as from a newer version, and no update would bring it in.
    static func isShare(_ recordType: CKRecord.RecordType) -> Bool {
        recordType == CKRecord.SystemType.share
    }

    /// The record as sync reads it, or `nil` for one Markneat never writes (`syncID`), a share (`isShare`), or another
    /// person's note whose share has a name sync refuses, which this account couldn't leave. One whose type this version
    /// doesn't know arrives as from a newer version, so its zone is held back rather than half understood. An asset is
    /// copied into `staging` (the engine removes its own copy), unless `staging` is `nil`, as for a record this Mac just
    /// saved, whose asset is its own.
    static func syncRecord(_ ckRecord: CKRecord, scope: CKDatabase.Scope, staging: URL?) -> SyncRecord? {
        guard !isShare(ckRecord.recordType), let id = syncID(ckRecord.recordID, scope: scope) else {
            return nil
        }
        let shareName = ckRecord.share?.recordID.recordName
        if scope == .shared, let shareName, !SyncRecordID.isValidName(shareName) {
            return nil
        }
        let values = ckRecord.encryptedValues
        let type = SyncRecordType(rawValue: ckRecord.recordType)
        var content: SyncContent?
        if let data = values[contentField] as? Data {
            content = .inline(data)
        } else if let staging, let asset = ckRecord[assetField] as? CKAsset, let url = asset.fileURL {
            content = stage(url, in: staging).map(SyncContent.file)
        }
        var record = SyncRecord(
            id: id,
            // A type this version doesn't know is only ever held back, by its version, so this one stands in.
            type: type ?? .file,
            payload: Data(((values[payloadField] as? String) ?? "").utf8),
            content: content,
            schemaVersion: type == nil ? .max : (values[schemaVersionField] as? Int) ?? .max,
            editedAt: (values[editedAtField] as? Date) ?? ckRecord.modificationDate ?? .distantPast,
            systemFields: archive(ckRecord),
            serverModifiedAt: ckRecord.modificationDate,
            changeTag: ckRecord.recordChangeTag,
            serverCreatedAt: ckRecord.creationDate,
            parent: ckRecord.parent?.recordID.recordName,
            shareName: shareName,
            modifiedBy: ckRecord.lastModifiedUserRecordID.map { editor($0.recordName) }
        )
        record.createdBy = ckRecord.creatorUserRecordID.map { editor($0.recordName) }
        record.isUnknownType = type == nil
        return record
    }

    /// `share` as sync reads it, or `nil` for one Markneat never writes (`syncID`).
    static func shareInfo(_ share: CKShare, scope: CKDatabase.Scope) -> SyncShareInfo? {
        guard let id = syncID(share.recordID, scope: scope) else {
            return nil
        }
        return SyncShareInfo(
            id: id,
            access: access(of: share.currentUserParticipant),
            participantCount: share.participants.filter(isPerson).count,
            byLink: share.publicPermission != .none,
            linkCanEdit: share.publicPermission == .readWrite,
            title: share[CKShare.SystemFieldKey.title] as? String,
            ownerName: name(of: share.owner),
            userName: name(of: share.currentUserParticipant),
            people: people(of: share)
        )
    }

    /// The account a user record name stands for: CloudKit names this one's `CKCurrentUserDefaultName`.
    static func editor(_ userRecordName: String) -> SyncEditor {
        userRecordName == CKCurrentUserDefaultName ? .thisAccount : .account(userRecordName)
    }

    static func isPerson(_ participant: CKShare.Participant) -> Bool {
        isPerson(participant.role, participant.acceptanceStatus, isNamed: participant.userIdentity.lookupInfo != nil)
    }

    /// Whether a participant is someone other than the owner who joined or was invited by name: Copy Link adds a pending
    /// one-time link each time, which no `lookupInfo` names and whoever opens it first takes.
    static func isPerson(_ role: CKShare.ParticipantRole, _ status: CKShare.ParticipantAcceptanceStatus, isNamed: Bool) -> Bool {
        role != .owner && status != .removed && (status != .pending || isNamed)
    }

    static func access(of participant: CKShare.Participant?) -> SyncShareInfo.Access {
        let isOwner = participant?.role == .owner
        return SyncShareInfo.Access(
            isOwner: isOwner,
            permission: isOwner || participant?.permission == .readWrite ? .readWrite : .readOnly,
            canInvite: isOwner || participant?.role == .administrator
        )
    }

    /// `nil` when CloudKit gives no name: a participant's copy of a share can carry empty parts, which read as a blank one.
    static func name(of participant: CKShare.Participant?) -> String? {
        let name = participant?.userIdentity.nameComponents.map { PersonNameComponentsFormatter().string(from: $0) }
        return name?.isEmpty == false ? name : nil
    }

    private static func stage(_ url: URL, in folder: URL) -> URL? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let copy = folder.appendingPathComponent(UUID().uuidString)
        return (try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : copy
    }

    static func archive(_ record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private static func unarchive(_ data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else {
            return nil
        }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    /// Whether `error` says the network is down, or every part of a partial failure does, which a refetch is tried once
    /// more for, rather than taken as one that fell short (`SyncTransportDelegate.transportFetchFailed`).
    static func isNetworkFailure(_ error: any Error) -> Bool {
        guard let error = error as? CKError else {
            return false
        }
        if error.code == .partialFailure, let parts = error.partialErrorsByItemID?.values, !parts.isEmpty {
            return parts.allSatisfy(isNetworkFailure)
        }
        return [.networkUnavailable, .networkFailure].contains(error.code)
    }

    /// `error`'s CloudKit code, for a log; -1 for an error of another kind.
    static func code(of error: any Error) -> Int {
        (error as? CKError)?.code.rawValue ?? -1
    }

    /// `error` as a log may show it: Markneat's own case, or the error's domain and code, never its text or `userInfo`.
    static func logReason(_ error: any Error) -> String {
        if let error = error as? CloudKitShareError {
            return "\(error)"
        }
        if let error = error as? CKError {
            let parts = Set((error.partialErrorsByItemID ?? [:]).values.map(code(of:))).sorted()
            return "CloudKit error \(error.code.rawValue)" + (parts.isEmpty ? "" : " (\(parts.map(String.init).joined(separator: ", ")))")
        }
        let error = error as NSError
        return "\(error.domain) error \(error.code)"
    }

    /// Fixed words for each error, never its `userInfo`, which can carry server records. In the shared database a full
    /// quota is the owner's.
    static func describe(_ error: any Error, scope: CKDatabase.Scope = .private) -> String {
        guard let error = error as? CKError else {
            return "Markneat couldn't sync with iCloud."
        }
        switch error.code {
        case .quotaExceeded where scope == .shared:
            return "The iCloud storage of someone who shared a note with you is full, so your changes stay on this device. "
                + "Choose Sync Now once they make room."
        case .networkUnavailable, .networkFailure:
            return "Markneat couldn't reach iCloud. It tries again when it's back online."
        case .serviceUnavailable, .requestRateLimited, .zoneBusy:
            return "iCloud is busy. Markneat tries again shortly."
        case .quotaExceeded:
            return "Your iCloud storage is full, so some changes stay on this device. Make room, then choose Sync Now."
        case .notAuthenticated:
            return "Sign in to iCloud to sync."
        case .accountTemporarilyUnavailable:
            return "Your iCloud account is unavailable for now. Markneat tries again later."
        default:
            return "iCloud refused a change (error \(error.code.rawValue)). Sync Now tries again."
        }
    }
}

/// What the engine reports sending, as sync reads it. The engine drops a failed change from its queue unless the error
/// was a passing one, so each failure says what sync must do instead (`WorkspaceSync.handleSent`), which sends anything
/// merely failed again on Sync Now.
enum CloudKitSendResults {
    /// Whether a send refused its one record alone, which is then too large on its own, whatever its estimate said.
    static func isAlone(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) -> Bool {
        sent.failedRecordSaves.count == 1 && sent.savedRecords.isEmpty && sent.deletedRecordIDs.isEmpty && sent.failedRecordDeletes.isEmpty
    }

    /// `alone` when one record was all that was sent, so a refusal as too large is its own. A conflict's server record
    /// copies its asset into `staging` to apply it.
    static func results(
        _ sent: CKSyncEngine.Event.SentRecordZoneChanges,
        alone: Bool = false,
        scope: CKDatabase.Scope,
        staging: URL
    ) -> [SyncSendResult] {
        var results = sent.savedRecords.compactMap { CloudKitRecords.syncRecord($0, scope: scope, staging: nil).map(SyncSendResult.saved) }
        for failure in sent.failedRecordSaves {
            if let id = CloudKitRecords.syncID(failure.record.recordID, scope: scope) {
                results.append(saveFailure(of: id, failure.record, failure.error, alone: alone, scope: scope, staging: staging))
            }
        }
        results += sent.deletedRecordIDs.compactMap { CloudKitRecords.syncID($0, scope: scope).map(SyncSendResult.deleted) }
        for (recordID, error) in sent.failedRecordDeletes {
            guard let id = CloudKitRecords.syncID(recordID, scope: scope) else {
                continue
            }
            // Already gone, with its zone or alone, is as good as deleted.
            let isGone = [.unknownItem, .zoneNotFound, .userDeletedZone].contains(error.code)
            if isGone {
                results.append(.deleted(id))
            } else if let refused = permissionDenied(id, error, scope: scope) {
                results.append(refused)
            } else {
                results.append(.failed(id, CloudKitRecords.describe(error), offline: CloudKitRecords.isNetworkFailure(error)))
            }
        }
        return results
    }

    /// What a send that threw tells sync beyond the engine's events: nothing for a partial failure, whose every refused
    /// change the engine reported first (`sentRecordZoneChanges`, `sentDatabaseChanges`) and sync handled, as a conflict
    /// merged; reported again, two Macs editing one note would read as a failed sync.
    static func sendFailure(_ error: any Error, scope: CKDatabase.Scope) -> SyncSendResult? {
        (error as? CKError)?.code == .partialFailure
            ? nil : .failed(nil, CloudKitRecords.describe(error, scope: scope), offline: CloudKitRecords.isNetworkFailure(error))
    }

    static func results(_ sent: CKSyncEngine.Event.SentDatabaseChanges, scope: CKDatabase.Scope) -> [SyncSendResult] {
        var results = sent.savedZones.compactMap { CloudKitRecords.zone($0.zoneID, scope: scope).map(SyncSendResult.zoneSaved) }
        results += sent.failedZoneSaves.compactMap { failure in
            CloudKitRecords.zone(failure.zone.zoneID, scope: scope).map { .zoneSaveFailed($0, CloudKitRecords.describe(failure.error)) }
        }
        results += sent.deletedZoneIDs.compactMap { CloudKitRecords.zone($0, scope: scope).map(SyncSendResult.zoneDeleted) }
        for (zoneID, error) in sent.failedZoneDeletes {
            guard let zone = CloudKitRecords.zone(zoneID, scope: scope) else {
                continue
            }
            let isGone = [.zoneNotFound, .userDeletedZone].contains(error.code)
            let offline = CloudKitRecords.isNetworkFailure(error)
            results.append(isGone ? .zoneDeleted(zone) : .failed(nil, CloudKitRecords.describe(error), offline: offline))
        }
        return results
    }

    /// What a save that failed asks of sync. Only a record too large on its own is kept here for good; one that merely
    /// overflowed its batch, as another in it can make it, is sent again (`CloudKitSyncTransport` shrinks the next).
    static func saveFailure(
        of id: SyncRecordID,
        _ record: CKRecord,
        _ error: CKError,
        alone: Bool = false,
        scope: CKDatabase.Scope,
        staging: URL
    ) -> SyncSendResult {
        switch error.code {
        case .serverRecordChanged:
            guard let server = error.serverRecord.flatMap({ CloudKitRecords.syncRecord($0, scope: scope, staging: staging) }) else {
                return .failed(id, CloudKitRecords.describe(error))
            }
            return .conflict(id, server: server)
        case .zoneNotFound:
            return .zoneMissing(id)
        case .userDeletedZone:
            // Deleted in System Settings, which the next fetch reports as purged: never made again from here.
            return .failed(id, CloudKitRecords.describe(error))
        case .unknownItem:
            return .missingOnServer(id)
        case .limitExceeded where alone || CloudKitRecords.estimatedSize(record) > CloudKitRecords.recordByteLimit:
            return .tooLarge(id)
        default:
            return permissionDenied(id, error, scope: scope)
                ?? .failed(id, CloudKitRecords.describe(error, scope: scope), offline: CloudKitRecords.isNetworkFailure(error))
        }
    }

    /// Only another person's zone refuses this account a change; in its own, the refusal is a failure like any other.
    private static func permissionDenied(_ id: SyncRecordID, _ error: CKError, scope: CKDatabase.Scope) -> SyncSendResult? {
        error.code == .permissionFailure && scope == .shared ? .permissionDenied(id) : nil
    }

    static func reason(_ reason: CKDatabase.DatabaseChange.Deletion.Reason) -> SyncZoneDeletionReason {
        switch reason {
        case .deleted: .deleted
        case .purged: .purged
        case .encryptedDataReset: .encryptedDataReset
        @unknown default: .deleted
        }
    }
}
