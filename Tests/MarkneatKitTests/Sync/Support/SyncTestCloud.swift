import Foundation

@testable import MarkneatKit

/// An in-memory iCloud private database shared by the test Macs: records carry change tags, saves that expected an
/// older tag conflict, a save into a missing zone fails, and every change gets a sequence number fetches read from.
/// Its notes can be shared with other accounts on the same `SyncTestServer` (`SyncTestCloud+Sharing.swift`).
@MainActor
final class SyncTestCloud {
    var account: String?
    let timeline: SyncTestTimeline
    /// What reading the account throws, as when iCloud can't be reached.
    var accountFailure: (any Error)?
    private(set) var zones: Set<SyncZone> = []
    private(set) var records: [SyncRecordID: SyncRecord] = [:]

    struct ZoneDeletion {
        let sequence: Int
        let zone: SyncZone
        let reason: SyncZoneDeletionReason
    }

    /// Each record change by sequence, and each zone deletion with its reason.
    private(set) var recordLog: [(sequence: Int, id: SyncRecordID)] = []
    private(set) var zoneLog: [ZoneDeletion] = []
    /// The largest content a save accepts, in bytes; larger ones are refused as too large.
    var contentLimit: Int?
    /// Why zone saves are refused, as with iCloud storage full; `nil` takes them.
    var refusesZoneSaves: String?
    /// Whether each record's tag counts its own saves, starting again once it's made afresh, as CloudKit's do, so a record
    /// in a zone made again can carry the tag the old one had; otherwise every change takes the next of one sequence.
    var tagsCountPerRecord = false
    private var versions: [SyncRecordID: Int] = [:]
    /// The notes this account shares, by their share's record name.
    var shares: [String: Share] = [:]
    /// Whether CloudKit names this account to itself in a share it reads, as it doesn't the owner on its own Mac.
    var namesItself = true
    /// The accounts this account's shares name to no one else, as CloudKit does Managed Apple Accounts.
    var unnamedAccounts: Set<String> = []
    /// Every share's record ID, ended ones too, so deleting one's record reads as leaving it however it ended.
    var issuedShares: Set<SyncRecordID> = []
    /// Each change to a share's record, its ending included, by sequence.
    var shareLog: [(sequence: Int, id: SyncRecordID)] = []

    init(account: String? = "account-a", timeline: SyncTestTimeline = SyncTestTimeline()) {
        self.account = account
        self.timeline = timeline
    }

    var sequence: Int {
        timeline.sequence
    }

    /// The true time, which each test Mac's clock is offset from. Reading it moves it on a little, as time passes between
    /// any two steps.
    func now() -> Date {
        timeline.time += 0.001
        return timeline.time
    }

    func tick(_ seconds: TimeInterval = 1) {
        timeline.time += seconds
    }

    /// The sequence number of a change made now.
    @discardableResult
    func nextSequence() -> Int {
        timeline.sequence += 1
        return timeline.sequence
    }

    func record(_ id: SyncRecordID) -> SyncRecord? {
        records[id]
    }

    /// Stores a record as another Mac with any Markneat might have, bypassing every check.
    func plant(_ record: SyncRecord) {
        zones.insert(record.id.zone)
        let sequence = nextSequence()
        var stored = record
        let tag = nextTag(for: record.id)
        stored.systemFields = Data(tag.utf8)
        stored.changeTag = tag
        stored.serverModifiedAt = now()
        stored.serverCreatedAt = records[record.id]?.serverCreatedAt ?? stored.serverModifiedAt
        stored.modifiedBy = record.modifiedBy ?? .account(ownerName)
        stored.createdBy = records[record.id]?.createdBy ?? stored.modifiedBy
        records[record.id] = stored
        recordLog.append((sequence, record.id))
    }

    /// Puts a file another of the account's devices sent in Notes, as the record `name`: a fetch brings records in the
    /// order of their names, and of two at one path the lesser keeps it.
    @discardableResult
    func plantPicture(_ name: String, at path: String, holding text: String) -> SyncRecordID {
        let (id, data) = (SyncRecordID(zone: .workspace(.notes), name: name), Data(text.utf8))
        let file = SyncPayloads.File(path: path, digest: SyncDigest.of(data), size: data.count)
        plant(SyncRecord(id: id, type: .file, payload: SyncPayloads.encode(file), content: .inline(data), modifiedBy: .thisAccount))
        return id
    }

    /// Changes the record at `id` on the server directly, giving it a new version.
    func restamp(_ id: SyncRecordID, _ change: (inout SyncRecord) -> Void) {
        guard var record = records[id] else {
            return
        }
        change(&record)
        let sequence = nextSequence()
        let tag = nextTag(for: id)
        record.systemFields = Data(tag.utf8)
        record.changeTag = tag
        record.serverModifiedAt = now()
        records[id] = record
        recordLog.append((sequence, id))
    }

    /// Saves `record` as `account` does, or the owner.
    func save(_ record: SyncRecord, by account: String? = nil) -> SyncSendResult {
        var content = record.content
        if case .file(let url) = content {
            // The staged copy goes once the send ends; the server keeps the bytes.
            content = (try? Data(contentsOf: url)).map(SyncContent.inline)
        }
        if let contentLimit, let data = content?.data(), data.count > contentLimit {
            return .tooLarge(record.id)
        }
        guard zones.contains(record.id.zone) else {
            return .zoneMissing(record.id)
        }
        // As CloudKit refuses a parent that's gone (`CKError.referenceViolation`).
        if let parent = record.parent, records[SyncRecordID(zone: record.id.zone, name: parent)] == nil {
            return .failed(record.id, "Reference violation")
        }
        if let existing = records[record.id] {
            guard record.systemFields == existing.systemFields else {
                return .conflict(record.id, server: existing)
            }
        } else if record.systemFields != nil {
            return .missingOnServer(record.id)
        }
        let sequence = nextSequence()
        var saved = record
        // As CloudKit keeps a field a save doesn't send.
        saved.content = content ?? records[record.id]?.content
        if record.payload.isEmpty, let existing = records[record.id] {
            saved.payload = existing.payload
        }
        // Only saving a share sets the record's.
        saved.shareName = records[record.id]?.shareName
        let tag = nextTag(for: record.id)
        saved.systemFields = Data(tag.utf8)
        saved.changeTag = tag
        saved.serverModifiedAt = now()
        saved.serverCreatedAt = records[record.id]?.serverCreatedAt ?? saved.serverModifiedAt
        saved.modifiedBy = .account(account.map(Self.userRecordName) ?? ownerName)
        saved.createdBy = records[record.id]?.createdBy ?? saved.modifiedBy
        records[record.id] = saved
        recordLog.append((sequence, record.id))
        var answer = saved
        // As the saved record CloudKit hands back may hold only the fields sent.
        answer.payload = record.payload
        return .saved(answer)
    }

    /// The tag of `id`'s next version (`tagsCountPerRecord`).
    private func nextTag(for id: SyncRecordID) -> String {
        guard tagsCountPerRecord else {
            return "tag-\(sequence)"
        }
        let version = (records[id] == nil ? 0 : versions[id] ?? 0) + 1
        versions[id] = version
        return "tag-\(version)"
    }

    func delete(_ id: SyncRecordID) -> SyncSendResult {
        // As CloudKit refuses to delete a record that children name.
        if records.values.contains(where: { $0.id.zone == id.zone && $0.parent == id.name }) {
            return .failed(id, "Reference violation")
        }
        if let share = records[id]?.shareName {
            shares[share] = nil
            shareLog.append((nextSequence(), SyncRecordID(zone: id.zone, name: share)))
        }
        records[id] = nil
        recordLog.append((nextSequence(), id))
        return .deleted(id)
    }

    func saveZone(_ zone: SyncZone) -> SyncSendResult {
        if let refusesZoneSaves {
            return .zoneSaveFailed(zone, refusesZoneSaves)
        }
        zones.insert(zone)
        return .zoneSaved(zone)
    }

    func deleteZone(_ zone: SyncZone, reason: SyncZoneDeletionReason = .deleted) -> SyncSendResult {
        zones.remove(zone)
        records = records.filter { $0.key.zone != zone }
        shares = shares.filter { $0.value.root.zone != zone }
        zoneLog.append(ZoneDeletion(sequence: nextSequence(), zone: zone, reason: reason))
        return .zoneDeleted(zone)
    }

    /// Everything the database holds for the account signed in, to sign back in to later (`restore`).
    struct Snapshot {
        let account: String?
        let zones: Set<SyncZone>
        let records: [SyncRecordID: SyncRecord]
        let recordLog: [(sequence: Int, id: SyncRecordID)]
        let zoneLog: [ZoneDeletion]
        let versions: [SyncRecordID: Int]
        let shares: [String: Share]
        let shareLog: [(sequence: Int, id: SyncRecordID)]
    }

    func snapshot() -> Snapshot {
        Snapshot(
            account: account, zones: zones, records: records, recordLog: recordLog, zoneLog: zoneLog, versions: versions, shares: shares,
            shareLog: shareLog
        )
    }

    /// Signs back in to the account `snapshot` was taken of, as it was then.
    func restore(_ snapshot: Snapshot) {
        account = snapshot.account
        zones = snapshot.zones
        records = snapshot.records
        recordLog = snapshot.recordLog
        zoneLog = snapshot.zoneLog
        versions = snapshot.versions
        shares = snapshot.shares
        shareLog = snapshot.shareLog
    }

    /// Signs in as another account, whose database is empty: nothing of the last one's is visible, deleted or not.
    func signIn(as account: String) {
        self.account = account
        zones = []
        records = [:]
        recordLog = []
        zoneLog = []
        shares = [:]
        shareLog = []
    }

    /// What deleting Markneat's data in System Settings, or resetting encrypted data, does.
    func wipe(reason: SyncZoneDeletionReason) {
        for zone in zones {
            _ = deleteZone(zone, reason: reason)
        }
    }

    /// The files a workspace's zone holds, by path, as text.
    func files(in workspace: WorkspaceID) -> [String: String] {
        var files: [String: String] = [:]
        for (id, record) in records where id.zone == .workspace(workspace) && record.type == .file {
            if let file = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload), let data = record.content?.data() {
                files[file.path] = String(bytes: data, encoding: .utf8)
            }
        }
        return files
    }

    /// The folders a workspace's zone holds, by path.
    func folders(in workspace: WorkspaceID) -> Set<String> {
        Set(records.filter { $0.key.zone == .workspace(workspace) && $0.value.type == .folder }.compactMap { record in
            SyncPayloads.decode(SyncPayloads.Folder.self, from: record.value.payload)?.path
        })
    }
}
