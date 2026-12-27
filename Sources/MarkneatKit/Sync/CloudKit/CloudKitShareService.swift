import CloudKit
import Foundation

/// A share link the person opened, as macOS hands it to the app, which leaves CloudKit to the transport.
public typealias CloudKitShareMetadata = CKShare.Metadata

/// What the share service reads and saves: the private or shared database, or a test's stand-in.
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
    /// Where the shares of notes others share with this account are.
    private let sharedDatabase: any ShareDatabase

    /// Only where `WorkspaceSync.iCloud` made a sync, since `CKContainer` traps elsewhere.
    public convenience init(containerIdentifier: String = SyncAvailability.containerIdentifier) {
        let container = CKContainer(identifier: containerIdentifier)
        self.init(containerIdentifier: containerIdentifier, database: container.privateCloudDatabase, sharedDatabase: container.sharedCloudDatabase)
    }

    init(containerIdentifier: String, database: any ShareDatabase, sharedDatabase: any ShareDatabase) {
        self.containerIdentifier = containerIdentifier
        self.database = database
        self.sharedDatabase = sharedDatabase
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
            let share = CKShare(rootRecord: root, shareID: CKRecord.ID(recordName: note.newShare, zoneID: root.recordID.zoneID))
            share[CKShare.SystemFieldKey.title] = note.title as CKRecordValue
            let results = try await database.modifyRecords(
                saving: [root, share], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true
            ).saveResults
            if case .failure(let error) = results[root.recordID], (error as? CKError)?.code == .serverRecordChanged {
                continue
            }
            let errors = results.values.compactMap { result in if case .failure(let error) = result { error } else { nil } }
            // An atomic save fails the records it didn't refuse with `.batchRequestFailed`, which says nothing of why.
            if let error = errors.first(where: { ($0 as? CKError)?.code != .batchRequestFailed }) ?? errors.first {
                throw error
            }
            guard let saved = try results[share.recordID]?.get() as? CKShare else {
                throw CloudKitShareError.notSaved
            }
            return saved
        }
        throw CloudKitShareError.notSaved
    }

    /// The share `id` names in another person's zone, which this account takes part in.
    func receivedShare(_ id: SyncRecordID) async throws -> CKShare {
        guard let share = try await sharedDatabase.record(for: CloudKitRecords.recordID(id)) as? CKShare else {
            throw CloudKitShareError.notANote
        }
        return share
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

    /// The note `metadata`'s share holds, read before accepting it; `nil` for any but a note of Markneat's.
    public func note(in metadata: CKShare.Metadata) -> SharedNoteLink? {
        let isOwner = metadata.participantRole == .owner
        let root = Self.root(
            of: metadata.hierarchicalRootRecordID, sharedAs: metadata.share.recordID,
            in: metadata.containerIdentifier, of: containerIdentifier, isOwner: isOwner
        )
        return root.map { SharedNoteLink(root: $0, title: metadata.share[CKShare.SystemFieldKey.title] as? String, isOwner: isOwner) }
    }

    /// Accepts `metadata`'s share for this account. Its owner opening their own link accepts nothing.
    public func accept(_ metadata: CKShare.Metadata) async throws {
        guard let note = note(in: metadata) else {
            throw CloudKitShareError.notANote
        }
        if !note.isOwner {
            do {
                _ = try await container.accept(metadata)
            } catch {
                SyncLog.logger.error("Couldn't accept a shared note: \(CloudKitRecords.logReason(error), privacy: .public)")
                throw error
            }
        }
    }

    /// The note a share's metadata names as its root, or `nil` for anything but a note in a workspace's zone of Markneat's
    /// container: `isOwner` for its owner's own zone. `nil` too for a `share` sync can't name (`CloudKitRecords.syncID`).
    static func root(
        of recordID: CKRecord.ID?, sharedAs share: CKRecord.ID, in container: String, of ours: String, isOwner: Bool
    ) -> SyncRecordID? {
        let scope: CKDatabase.Scope = isOwner ? .private : .shared
        guard container == ours, CloudKitRecords.syncID(share, scope: scope) != nil,
              let id = recordID.flatMap({ CloudKitRecords.syncID($0, scope: scope) }) else {
            return nil
        }
        let isFile = id.name.hasPrefix(SyncRecordID.filePrefix) || id.name == SyncRecordID.welcomeName
        return id.zone != .library && isFile ? id : nil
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
