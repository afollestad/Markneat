import CloudKit
import Foundation

/// What the share service reads and saves: the private database, or a test's stand-in.
protocol ShareDatabase: Sendable {
    func record(for recordID: CKRecord.ID) async throws -> CKRecord
    func modifyRecords(
        saving recordsToSave: [CKRecord],
        deleting recordIDsToDelete: [CKRecord.ID],
        savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
        atomically: Bool
    ) async throws -> (saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>])
}

extension CKDatabase: ShareDatabase {}

/// Shares as the share sheet and accepting one need them, outside sync's engine, which learns of each from its next
/// fetch: a note's share (`CKShare(rootRecord:)`), made once and found again after, and a share someone accepted.
public final class CloudKitShareService: Sendable {
    /// How often a share is made again over a note another Mac saved meanwhile, as sync's engine may.
    private static let attempts = 3

    public let containerIdentifier: String
    private let database: any ShareDatabase

    /// Only where sync can run (`SyncAvailability.isEntitled`), since `CKContainer` traps elsewhere.
    public convenience init(containerIdentifier: String = SyncAvailability.containerIdentifier) {
        self.init(containerIdentifier: containerIdentifier, database: CKContainer(identifier: containerIdentifier).privateCloudDatabase)
    }

    init(containerIdentifier: String, database: any ShareDatabase) {
        self.containerIdentifier = containerIdentifier
        self.database = database
    }

    public var container: CKContainer {
        CKContainer(identifier: containerIdentifier)
    }

    /// The share of `note`, made should it have none yet, so sharing twice never makes a second. One it has already is
    /// titled with the note's name again, should that have changed. A share this Mac knows of that ended since is
    /// refused as `.notSynced`, so the note goes through what a first share does (`WorkspaceSync.shareNote`).
    public func prepareShare(of note: ShareableNote) async throws -> CKShare {
        for _ in 0..<Self.attempts {
            let root = try await database.record(for: CloudKitRecords.recordID(note.root))
            if let existing = try await share(of: root) {
                return await retitled(existing, note.title)
            }
            guard note.share == nil else {
                throw CloudKitShareError.notSynced
            }
            try Self.stamp(root, editor: note.editor, digest: note.digest)
            let share = CKShare(rootRecord: root)
            share[CKShare.SystemFieldKey.title] = note.title as CKRecordValue
            let results = try await database.modifyRecords(
                saving: [root, share], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true
            ).saveResults
            if case .failure(let error) = results[root.recordID] {
                guard (error as? CKError)?.code == .serverRecordChanged else {
                    throw error
                }
                continue
            }
            guard let saved = try results[share.recordID]?.get() as? CKShare else {
                throw CloudKitShareError.notSaved
            }
            return saved
        }
        throw CloudKitShareError.notSaved
    }

    /// Ends `note`'s share: whoever it reached loses the note.
    public func stopSharing(_ note: ShareableNote) async throws {
        let root = try await database.record(for: CloudKitRecords.recordID(note.root))
        guard let share = root.share?.recordID else {
            return
        }
        let results = try await database.modifyRecords(saving: [], deleting: [share], savePolicy: .ifServerRecordUnchanged, atomically: true)
        if case .failure(let error as CKError) = results.deleteResults[share], error.code != .unknownItem {
            throw error
        }
    }

    /// Accepts `metadata`'s share for this account and says what it shares. Its owner opening their own link accepts
    /// nothing.
    public func accept(_ metadata: CKShare.Metadata) async throws -> AcceptedShare {
        let isOwner = metadata.participantRole == .owner
        let rootID = metadata.hierarchicalRootRecordID
        guard let root = Self.root(of: rootID, in: metadata.containerIdentifier, of: containerIdentifier, isOwner: isOwner) else {
            throw CloudKitShareError.notANote
        }
        if !isOwner {
            _ = try await container.accept(metadata)
        }
        return AcceptedShare(root: root, title: metadata.share[CKShare.SystemFieldKey.title] as? String, isOwner: isOwner)
    }

    /// The note a share's metadata names as its root, or `nil` for anything but a note in a workspace's zone of Markneat's
    /// container: `isOwner` for its owner's own zone.
    static func root(of recordID: CKRecord.ID?, in container: String, of ours: String, isOwner: Bool) -> SyncRecordID? {
        guard container == ours, let recordID else {
            return nil
        }
        let zoneID = recordID.zoneID
        let zone = isOwner ? SyncZone(name: zoneID.zoneName) : SyncZone(name: zoneID.zoneName, sharedBy: zoneID.ownerName)
        let isFile = recordID.recordName.hasPrefix(SyncRecordID.filePrefix) || recordID.recordName == SyncRecordID.welcomeName
        guard let zone, zone != .library, isFile else {
            return nil
        }
        return SyncRecordID(zone: zone, name: recordID.recordName)
    }

    /// `root` as a share saves it: at the shared schema version, naming `editor`, never this Mac. One a newer Markneat
    /// wrote is refused, as rewriting its payload would drop what this version can't read, and so is one that doesn't
    /// hold `digest` (`ShareableNote.digest`).
    static func stamp(_ root: CKRecord, editor: String?, digest: String) throws {
        let values = root.encryptedValues
        guard root.recordType == SyncRecordType.file.rawValue else {
            throw CloudKitShareError.notANote
        }
        guard let version = values[CloudKitRecords.schemaVersionField] as? Int, version <= SyncBaseStore.version else {
            throw CloudKitShareError.newerVersion
        }
        let payload = Data(((values[CloudKitRecords.payloadField] as? String) ?? "").utf8)
        guard var file = SyncPayloads.decode(SyncPayloads.File.self, from: payload) else {
            throw CloudKitShareError.notANote
        }
        guard file.digest == digest else {
            throw CloudKitShareError.notSynced
        }
        file.editedOn = editor
        values[CloudKitRecords.payloadField] = String(bytes: SyncPayloads.encode(file), encoding: .utf8) ?? "{}"
        values[CloudKitRecords.schemaVersionField] = SyncPayloads.sharedSchemaVersion
    }

    /// `share` titled `title`, saved should that succeed; it needn't, since only invitations show it.
    private func retitled(_ share: CKShare, _ title: String) async -> CKShare {
        guard share[CKShare.SystemFieldKey.title] as? String != title else {
            return share
        }
        share[CKShare.SystemFieldKey.title] = title as CKRecordValue
        let saved = try? await database.modifyRecords(saving: [share], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
        return (try? saved?.saveResults[share.recordID]?.get()) as? CKShare ?? share
    }

    private func share(of root: CKRecord) async throws -> CKShare? {
        guard let id = root.share?.recordID else {
            return nil
        }
        do {
            return try await database.record(for: id) as? CKShare
        } catch let error as CKError where error.code == .unknownItem {
            return nil
        }
    }
}
