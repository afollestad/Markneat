import CloudKit
import Foundation
import Synchronization
import Testing

@testable import MarkneatKit

/// Making, finding, and ending a note's share, and finding another person's, against stand-ins for both databases (`CloudKitShareService`).
struct CloudKitShareServiceTests {
    /// The server's records, saved only as `.ifServerRecordUnchanged` would let them be: `conflicts` saves are refused
    /// as though another Mac saved the note first.
    private final class Database: ShareDatabase {
        let state = Mutex(ShareDatabaseState())

        func record(for recordID: CKRecord.ID) async throws -> CKRecord {
            try state.withLock { state in
                state.reads += 1
                guard let record = state.records[recordID] else {
                    throw CKError(.unknownItem)
                }
                guard let copy = record.copy() as? CKRecord else {
                    throw CKError(.internalError)
                }
                return copy
            }
        }

        func modifyRecords(
            saving recordsToSave: [CKRecord],
            deleting recordIDsToDelete: [CKRecord.ID],
            savePolicy: CKModifyRecordsOperation.RecordSavePolicy,
            atomically: Bool
        ) async throws -> (saveResults: [CKRecord.ID: Result<CKRecord, any Error>], deleteResults: [CKRecord.ID: Result<Void, any Error>]) {
            state.withLock { state in
                var saves: [CKRecord.ID: Result<CKRecord, any Error>] = [:]
                if state.conflicts > 0, !recordsToSave.isEmpty {
                    state.conflicts -= 1
                    for record in recordsToSave {
                        saves[record.recordID] = .failure(CKError(.serverRecordChanged))
                    }
                    return (saves, [:])
                }
                if let refusal = state.shareRefusal, recordsToSave.contains(where: { $0 is CKShare }) {
                    for record in recordsToSave {
                        saves[record.recordID] = .failure(CKError(record is CKShare ? refusal : .batchRequestFailed))
                    }
                    return (saves, [:])
                }
                for record in recordsToSave {
                    state.records[record.recordID] = record
                    saves[record.recordID] = .success(record)
                }
                state.saves.append(recordsToSave.map(\.recordID))
                var deletes: [CKRecord.ID: Result<Void, any Error>] = [:]
                for id in recordIDsToDelete {
                    deletes[id] = state.records.removeValue(forKey: id) == nil ? .failure(CKError(.unknownItem)) : .success(())
                    state.deletions.append(id)
                }
                return (saves, deletes)
            }
        }
    }

    private let rootID = SyncRecordID(zone: .workspace(.notes), name: "file-plan")
    private let database = Database()
    private let sharedDatabase = Database()

    private var service: CloudKitShareService {
        CloudKitShareService(containerIdentifier: SyncAvailability.containerIdentifier, database: database, sharedDatabase: sharedDatabase)
    }

    private func note(editor: String? = "Aidan", digest: String = "abc", title: String = "Plan") -> ShareableNote {
        ShareableNote(root: rootID, share: nil, newShare: "Share-new", editor: editor, digest: digest, title: title)
    }

    /// Puts the note on the server, as a Mac saved it.
    @discardableResult
    private func saveRoot(version: Int = SyncPayloads.schemaVersion) -> SyncPayloads.File {
        let file = SyncPayloads.File(path: "Plan.md", digest: "abc", size: 3, editedOn: "Work Mac", basedOn: "old")
        let content = SyncContent.inline(Data("abc".utf8))
        let record = SyncRecord(id: rootID, type: .file, payload: SyncPayloads.encode(file), content: content, schemaVersion: version)
        database.state.withLock { $0.records[CloudKitRecords.recordID(rootID)] = CloudKitRecords.ckRecord(record) }
        return file
    }

    private func serverRoot() throws -> SyncRecord {
        let record = try #require(database.state.withLock { $0.records[CloudKitRecords.recordID(rootID)] })
        return try #require(CloudKitRecords.syncRecord(record, scope: .private, staging: nil))
    }

    @Test
    func aShareAnotherPersonOwnsIsReadFromTheSharedDatabase() async throws {
        let zone = SyncZone.shared(owner: "_owner", workspace: .notes)
        let root = CKRecord(recordType: SyncRecordType.file.rawValue, recordID: CloudKitRecords.recordID(SyncRecordID(zone: zone, name: "file-plan")))
        let share = CKShare(rootRecord: root)
        sharedDatabase.state.withLock { $0.records[share.recordID] = share }

        let found = try await service.receivedShare(SyncRecordID(zone: zone, name: share.recordID.recordName))

        #expect(found.recordID == share.recordID)
    }

    @Test
    func sharingANoteSavesItWithItsShareForThePersonNotTheMac() async throws {
        var file = saveRoot()

        let share = try await service.prepareShare(of: note())

        let root = try serverRoot()
        file.editedOn = "Aidan"
        #expect(SyncPayloads.decode(SyncPayloads.File.self, from: root.payload) == file)
        #expect(root.schemaVersion == SyncPayloads.sharedSchemaVersion)
        #expect(root.content == .inline(Data("abc".utf8)))
        #expect(root.shareName == "Share-new")
        #expect(share.recordID == CKRecord.ID(recordName: "Share-new", zoneID: CloudKitRecords.recordID(rootID).zoneID))
        #expect(share[CKShare.SystemFieldKey.title] as? String == "Plan")
        #expect(database.state.withLock(\.saves) == [[CloudKitRecords.recordID(rootID), share.recordID]])
    }

    @Test
    func sharingASharedNoteAgainFindsItsShare() async throws {
        saveRoot()
        let first = try await service.prepareShare(of: note())

        let again = try await service.prepareShare(of: note())

        #expect(again.recordID == first.recordID)
        #expect(database.state.withLock(\.saves).count == 1)
    }

    @Test
    func aShareThisMacKnowsOfThatEndedIsRefused() async throws {
        saveRoot()
        let ended = ShareableNote(
            root: rootID, share: SyncRecordID(zone: rootID.zone, name: "share-gone"), newShare: "Share-new", editor: nil, digest: "abc", title: "Plan"
        )

        await #expect(throws: CloudKitShareError.notSynced) {
            try await service.prepareShare(of: ended)
        }
        #expect(database.state.withLock(\.saves).isEmpty)
    }

    @Test
    func aSharedNoteRenamedRetitlesItsShare() async throws {
        saveRoot()
        let first = try await service.prepareShare(of: note())

        let renamed = try await service.prepareShare(of: note(title: "Plans"))
        #expect(renamed[CKShare.SystemFieldKey.title] as? String == "Plans")
        #expect(database.state.withLock(\.saves).last == [first.recordID])
        _ = try await service.prepareShare(of: note(title: "Plans"))
        #expect(database.state.withLock(\.saves).count == 2)

        database.state.withLock { $0.conflicts = 1 }
        let unsaved = try await service.prepareShare(of: note(title: "Trips"))
        #expect(unsaved.recordID == first.recordID, "Its title is only what invitations show")
        #expect(database.state.withLock(\.saves).count == 2)
    }

    /// Until a share says, the person has no name to give.
    @Test
    func aNoteAnotherMacSavedFirstIsReadAgainAndShared() async throws {
        saveRoot()
        database.state.withLock { $0.conflicts = 1 }

        let share = try await service.prepareShare(of: note(editor: nil))

        #expect(try serverRoot().shareName == share.recordID.recordName)
        #expect(try SyncPayloads.decode(SyncPayloads.File.self, from: serverRoot().payload)?.editedOn == nil)
        #expect(database.state.withLock(\.reads) == 2)
    }

    @Test
    func aNoteThatKeepsChangingIsntShared() async throws {
        saveRoot()
        database.state.withLock { $0.conflicts = 3 }

        await #expect(throws: CloudKitShareError.notSaved) { try await service.prepareShare(of: note()) }
        #expect(try serverRoot().shareName == nil)
    }

    @Test
    func aRefusedShareThrowsItsOwnErrorNotTheBatchsFailure() async throws {
        saveRoot()
        database.state.withLock { $0.shareRefusal = .managedAccountRestricted }

        let error = await #expect(throws: CKError.self) { try await service.prepareShare(of: note()) }
        #expect(error?.code == .managedAccountRestricted)
        #expect(CloudKitRecords.logReason(try #require(error)) == "CloudKit error \(CKError.Code.managedAccountRestricted.rawValue)")
    }

    @Test
    func aNoteWhoseChangesArentSentYetIsntShared() async throws {
        saveRoot()

        await #expect(throws: CloudKitShareError.notSynced) { try await service.prepareShare(of: note(digest: "rewritten")) }
        #expect(database.state.withLock(\.saves).isEmpty)
    }

    @Test
    func aNoteANewerMarkneatWroteIsntShared() async throws {
        saveRoot(version: SyncBaseStore.version + 1)

        await #expect(throws: CloudKitShareError.newerVersion) { try await service.prepareShare(of: note()) }
        #expect(database.state.withLock(\.saves).isEmpty)
    }

    @Test
    func stoppingDeletesTheShareAndOneGoneAlreadyIsFine() async throws {
        saveRoot()
        let share = try await service.prepareShare(of: note())

        try await service.stopSharing(note())
        #expect(database.state.withLock { $0.records[share.recordID] } == nil)
        // The note still names it until the server's next version of it.
        try await service.stopSharing(note())
        #expect(database.state.withLock(\.deletions) == [share.recordID, share.recordID])
    }

    @Test
    func aShareIsAcceptedOnlyForANoteInAWorkspaceOfMarkneatsContainer() {
        let ours = SyncAvailability.containerIdentifier
        func recordID(_ name: String, zone: String, owner: String = "_owner") -> CKRecord.ID {
            CKRecord.ID(recordName: name, zoneID: CKRecordZone.ID(zoneName: zone, ownerName: owner))
        }
        let note = recordID("file-plan", zone: "workspace-notes")
        func root(_ note: CKRecord.ID?, _ container: String, _ ours: String, _ isOwner: Bool, as share: String = "Share-1") -> SyncRecordID? {
            let share = recordID(share, zone: "workspace-notes")
            return CloudKitShareService.root(of: note, sharedAs: share, in: container, of: ours, isOwner: isOwner)
        }

        #expect(root(note, ours, ours, false) == SyncRecordID(zone: .shared(owner: "_owner", workspace: .notes), name: "file-plan"))
        #expect(root(recordID("welcome", zone: "workspace-notes"), ours, ours, false)?.name == "welcome")
        #expect(root(note, ours, ours, true) == SyncRecordID(zone: .workspace(.notes), name: "file-plan"), "Its owner's own link")
        #expect(root(note, "iCloud.com.example.other", ours, false) == nil)
        #expect(root(nil, ours, ours, false) == nil, "A whole zone's share")
        #expect(root(recordID("settings", zone: "library"), ours, ours, false) == nil)
        #expect(root(recordID("folder-1", zone: "workspace-notes"), ours, ours, false) == nil)
        #expect(root(recordID("workspace", zone: "workspace-notes"), ours, ours, false) == nil)
        #expect(root(recordID("file-plan", zone: "workspace-notes", owner: "../x"), ours, ours, false) == nil)
        #expect(root(recordID("file-/../../x", zone: "workspace-notes"), ours, ours, false) == nil)
        #expect(root(note, ours, ours, false, as: "my share") == nil)
    }
}

/// What `CloudKitShareServiceTests`' database holds and did.
private struct ShareDatabaseState {
    var records: [CKRecord.ID: CKRecord] = [:]
    var conflicts = 0
    /// Refuses saving a share, as the account's organization or the server can.
    var shareRefusal: CKError.Code?
    var reads = 0
    var saves: [[CKRecord.ID]] = []
    var deletions: [CKRecord.ID] = []
}
