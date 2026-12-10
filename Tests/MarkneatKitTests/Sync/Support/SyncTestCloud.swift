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
    /// Every share's record ID, ended ones too, so deleting one's record reads as leaving it however it ended.
    var issuedShares: Set<SyncRecordID> = []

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
        records[record.id] = stored
        recordLog.append((sequence, record.id))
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

    func save(_ record: SyncRecord) -> SyncSendResult {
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
        // Only saving a share sets the record's.
        saved.shareName = records[record.id]?.shareName
        let tag = nextTag(for: record.id)
        saved.systemFields = Data(tag.utf8)
        saved.changeTag = tag
        saved.serverModifiedAt = now()
        saved.serverCreatedAt = records[record.id]?.serverCreatedAt ?? saved.serverModifiedAt
        records[record.id] = saved
        recordLog.append((sequence, record.id))
        return .saved(saved)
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
        if let share = records[id]?.shareName {
            shares[share] = nil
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
    }

    func snapshot() -> Snapshot {
        Snapshot(account: account, zones: zones, records: records, recordLog: recordLog, zoneLog: zoneLog, versions: versions, shares: shares)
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
    }

    /// Signs in as another account, whose database is empty: nothing of the last one's is visible, deleted or not.
    func signIn(as account: String) {
        self.account = account
        zones = []
        records = [:]
        recordLog = []
        zoneLog = []
        shares = [:]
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

/// One Mac's connection to `SyncTestCloud`, sending and fetching only when a test says so. Fetched content larger than
/// a record carries arrives as a staged file, as an asset does.
@MainActor
final class SyncTestTransport: SyncTransport {
    weak var delegate: (any SyncTransportDelegate)?
    let cloud: SyncTestCloud
    let staging: URL
    private(set) var pending: [SyncPendingChange] = []
    private var seen = 0
    /// How often sync asked to fetch over from the start, and to fetch at all.
    private(set) var resets = 0
    private(set) var fetches = 0
    /// Runs while a batch is out, after the server took it and before its results are reported.
    var whileSending: (() -> Void)?
    /// Runs once a fetch has delivered its zones, before it's reported finished, as anything sync does meanwhile.
    var afterDelivering: (() async -> Void)?
    /// Whether fetching fails, as with no network: nothing is delivered and nothing finishes.
    var failsFetch = false
    /// Whether the next fetch fails for something other than the network, as a busy server: nothing is delivered and
    /// nothing finishes.
    var failsNextFetchOtherwise = false
    /// Whether sending fails, each change kept to be retried as the engine keeps it: as with no network, or, unless
    /// `cutsOffline`, a busy server.
    var failsSends = false
    /// Whether that's the whole send throwing, reported once and for no record, rather than each change failing.
    var failsSendsWhole = false
    /// Whether a whole fetch is cut short partway, as when the network is lost during one: the engine's tokens moved past
    /// what it fetched undelivered, so only a whole fetch brings that back. Other fetches go as usual.
    var cutsWholeFetches = false
    /// Whether the next incremental fetch is cut short, as when a zone fails partway: the engine's position moved past
    /// what it brought, so only a refetch brings that back.
    var cutsNextIncrementalFetch = false
    /// Whether those cuts, and `failsSends`' failures, are the network's, or another failure's.
    var cutsOffline = true
    /// Runs once a fetch is cut short or fails (`failsFetch`), as the engine beginning a fetch of its own meanwhile.
    var afterCutting: (() -> Void)?
    /// Whether a fetch from the start falls short, as one whose zone failed, rather than arriving whole.
    var fallsShort = false
    /// Whether the next fetch from the start, though it delivers its zones whole, ends counted as incremental, as a fresh
    /// engine's own fetch does.
    var endsNextWholeAsIncremental = false
    /// Whether a fetch delivers the library zone after the workspaces' rather than first, as `CKSyncEngine` may in an
    /// incremental fetch.
    var deliversLibraryLast = false
    /// Reorders each zone's changed records as a fetch delivers them, which `CKSyncEngine` does in no particular order.
    var ordersDelivery: (([SyncRecord]) -> [SyncRecord])?
    /// Zones deleted and made again since a fetch last looked, which, as `CloudKitSyncTransport` does, no fetch delivers
    /// but a whole one, every other falling short until one ends whole. Unlike the real one's, it's lost with this
    /// transport, and sends into such a zone aren't held back.
    private var held: Set<SyncZone> = []

    init(cloud: SyncTestCloud, staging: URL) {
        self.cloud = cloud
        self.staging = staging
    }

    func accountID() async throws -> String? {
        if let failure = cloud.accountFailure {
            throw failure
        }
        return cloud.account
    }

    /// As `CKSyncEngine` does, starts from the persisted state alone: a queue that wasn't persisted is gone.
    func start(with state: Data?, account: String) {
        seen = state.flatMap { String(bytes: $0, encoding: .utf8) }.flatMap(Int.init) ?? 0
        pending = []
    }

    func stop() {
        pending = []
    }

    func enqueue(_ changes: [SyncPendingChange]) {
        for change in changes {
            pending.removeAll { $0 == change || $0.isOpposite(of: change) }
            pending.append(change)
        }
    }

    func cancelPending(in zone: SyncZone) {
        pending.removeAll { $0.zone == zone }
    }

    /// Sends until nothing more is ready, as `CKSyncEngine` keeps sending what its delegate queues in response.
    func sendChanges() async {
        for _ in 0..<10 where !pending.isEmpty {
            guard sendBatch() else {
                return
            }
        }
    }

    /// Sends what's ready, in the order queued, as one of `CKSyncEngine`'s batches; `false` when nothing was ready, or
    /// sending failed.
    @discardableResult
    func sendBatch() -> Bool {
        let ready = pending.filter { delegate?.shouldSend($0) ?? false }
        guard !ready.isEmpty else {
            return false
        }
        let batch = ready.enumerated()
            .sorted { ($0.element.sendOrder, $0.offset) < ($1.element.sendOrder, $1.offset) }
            .map(\.element)
        guard !failsSends else {
            let offline = cutsOffline
            delegate?.transport(didSend: failsSendsWhole ? [.failed(nil, "Failed", offline: offline)] : batch.map { change in
                switch change {
                case .save(let id), .delete(let id): .failed(id, "Failed", offline: offline)
                case .saveZone(let zone): .zoneSaveFailed(zone, "Failed")
                case .deleteZone: .failed(nil, "Failed", offline: offline)
                }
            })
            return false
        }
        pending.removeAll { batch.contains($0) }
        var results: [SyncSendResult] = []
        defer {
            delegate?.transport(didSend: results)
        }
        for change in batch {
            switch change {
            case .saveZone(let zone):
                results.append(cloud.saveZone(zone))
            case .save(let id):
                if let record = delegate?.record(for: id) {
                    results.append(cloud.save(record))
                }
            case .delete(let id):
                results.append(cloud.delete(id))
            case .deleteZone(let zone):
                results.append(cloud.deleteZone(zone))
            }
        }
        whileSending?()
        return true
    }

    /// Whether this fetch fails before it delivers anything (`failsFetch`, `failsNextFetchOtherwise`), reported so.
    private func failsAtOnce() -> Bool {
        if failsFetch {
            delegate?.transportFetchFailed("Offline", lostChanges: false, offline: true)
            afterCutting?()
            return true
        }
        if failsNextFetchOtherwise {
            failsNextFetchOtherwise = false
            delegate?.transportFetchFailed("Busy", lostChanges: false)
            return true
        }
        return false
    }

    /// A fetch the engine begins on its own, as on a push or once the network is back.
    func fetchOnItsOwn() async {
        delegate?.transportWillFetchOnItsOwn()
        await fetchChanges()
    }

    /// As `CKSyncEngine` does, a fetch from no state is whole: it returns what exists, and no deletion of a zone or record.
    func fetchChanges() async {
        fetches += 1
        guard !failsAtOnce() else {
            return
        }
        let isWhole = seen == 0
        if isWhole ? cutsWholeFetches : cutsNextIncrementalFetch {
            if !isWhole {
                cutsNextIncrementalFetch = false
            }
            seen = cloud.sequence
            delegate?.transportFetchFailed(cutsOffline ? "Offline" : "Failed", lostChanges: true, offline: cutsOffline)
            afterCutting?()
            return
        }
        if isWhole, fallsShort {
            delegate?.transportFetchFailed("Fell short", lostChanges: true)
            delegate?.transportDidFinishFetching(wasWhole: false)
            return
        }
        reportZoneDeletions(isWhole: isWhole)
        let rank = { (zone: SyncZone) in self.deliversLibraryLast && zone == .library ? 1 : 0 }
        for (zone, ids) in changedRecords(isWhole: isWhole).sorted(by: { (rank($0.key), $0.key.name) < (rank($1.key), $1.key.name) }) {
            let sorted = ids.sorted()
            let changed = sorted.compactMap { cloud.record($0)?.staged(in: staging) }
            delegate?.transport(didFetch: SyncFetchedZone(
                zone: zone,
                changed: ordersDelivery?(changed) ?? changed,
                deleted: sorted.filter { cloud.record($0) == nil },
                isWhole: isWhole
            ))
        }
        await afterDelivering?()
        seen = cloud.sequence
        delegate?.transport(didUpdateState: Data(String(seen).utf8))
        let countsAsWhole = isWhole && !endsNextWholeAsIncremental
        if isWhole {
            endsNextWholeAsIncremental = false
        }
        // Only a fetch ending whole lets a zone made again go, as `CloudKitTransportState.remade`.
        if countsAsWhole {
            held = []
        } else if !held.isEmpty {
            delegate?.transportFetchFailed("Fell short", lostChanges: true)
        }
        delegate?.transportDidFinishFetching(wasWhole: countsAsWhole)
    }

    func resetState() {
        seen = 0
        resets += 1
    }

    /// Reports the zones deleted since the last fetch, and holds those deleted and made again since.
    private func reportZoneDeletions(isWhole: Bool) {
        guard !isWhole else {
            return
        }
        for entry in cloud.zoneLog where entry.sequence > seen && !cloud.zones.contains(entry.zone) {
            delegate?.transport(didDeleteZone: entry.zone, reason: entry.reason)
        }
        held.formUnion(cloud.zoneLog.filter { $0.sequence > seen && cloud.zones.contains($0.zone) }.map(\.zone))
    }

    /// The records each zone the fetch delivers changed since the last one, or holds in a whole fetch, every zone there.
    private func changedRecords(isWhole: Bool) -> [SyncZone: Set<SyncRecordID>] {
        var changed: [SyncZone: Set<SyncRecordID>] = [:]
        if isWhole {
            for zone in cloud.zones {
                changed[zone] = []
            }
        }
        let delivers = { (zone: SyncZone) in self.cloud.zones.contains(zone) && (isWhole || !self.held.contains(zone)) }
        for entry in cloud.recordLog where entry.sequence > seen && delivers(entry.id.zone) {
            if !isWhole || cloud.record(entry.id) != nil {
                changed[entry.id.zone, default: []].insert(entry.id)
            }
        }
        return changed
    }
}

extension SyncPendingChange {
    /// Zones exist before their records are saved, and go only after.
    fileprivate var sendOrder: Int {
        switch self {
        case .saveZone: 0
        case .save, .delete: 1
        case .deleteZone: 2
        }
    }

    func isOpposite(of other: SyncPendingChange) -> Bool {
        switch (self, other) {
        case (.save(let saved), .delete(let deleted)), (.delete(let deleted), .save(let saved)): saved == deleted
        default: false
        }
    }
}
