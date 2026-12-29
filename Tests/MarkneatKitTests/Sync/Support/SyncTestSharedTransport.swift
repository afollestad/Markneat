import Foundation

@testable import MarkneatKit

/// One Mac's shared database on a `SyncTestServer`: the notes other accounts share with this one and it accepted, each
/// with the files whose parent chain reaches it, grouped by owner and zone (`SyncZone.shared`). Writes go through to the
/// owner's database within what each share allows. A fetch diffs what this account reaches against what the last one
/// delivered, so losing a note however its share ended arrives as its records' deletions, its zone's, or both
/// (`lossArrives`), which real CloudKit may do either way.
@MainActor
final class SyncTestSharedTransport: SyncTransport {
    enum Loss {
        case zoneDeletion
        case recordDeletions
        case both
    }

    weak var delegate: (any SyncTransportDelegate)?
    let server: SyncTestServer
    /// This account's own database.
    let home: SyncTestCloud
    let staging: URL
    private(set) var pending: [SyncPendingChange] = []
    /// The change tag of each record the last fetch delivered, by ID as this account sees it; `nil` before the first.
    private var delivered: [SyncRecordID: String]?
    /// What the shares the last fetch delivered said then, so one that changed or ended since comes again, as its
    /// record would; kept in the state with `delivered`.
    private var deliveredShares: [SyncRecordID: String] = [:]
    /// How a zone this account no longer reaches anything in goes: a zone that still holds another share's records loses
    /// the rest as record deletions whatever this says.
    var lossArrives = Loss.both
    /// Whether a fetch delivers a zone's other records before the notes that root its shares, as `CKSyncEngine` may.
    var deliversChildrenFirst = true
    /// Runs after each zone is delivered, as a compare may between deliveries.
    var afterDelivering: (() -> Void)?
    /// Attempts only an owner may make, or that Markneat never should: none is ever expected.
    private(set) var zoneWrites = 0
    private(set) var unparentedSaves = 0
    private(set) var deletions = 0
    /// The saves refused because this account may only read, as they were sent.
    private(set) var refused: [SyncRecord] = []
    /// Fails every fetch, as when the network is down.
    var failsFetch = false
    /// Fails every save with this message, as a full quota does.
    var failsSaves: String?
    /// Keeps every save but answers it as failed, as when the reply is lost on the way back.
    var losesReplies = false
    private(set) var saves = 0

    init(server: SyncTestServer, home: SyncTestCloud, staging: URL) {
        self.server = server
        self.home = home
        self.staging = staging
    }

    private var account: String {
        home.account ?? ""
    }

    func accountID() async throws -> String? {
        if let failure = home.accountFailure {
            throw failure
        }
        return home.account
    }

    /// Runs as the shared database is asked where it is, which can take the network, with the account's own engine at work.
    var beforeStarting: (() async -> Void)?

    /// As `CKSyncEngine` does, starts from the persisted state alone.
    func start(with state: Data?, account: String) async {
        await beforeStarting?()
        let decoded = state.flatMap(Self.decode)
        delivered = decoded?.records
        deliveredShares = decoded?.shares ?? [:]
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

    func sendChanges() async {
        for _ in 0..<10 where !pending.isEmpty {
            let ready = pending.filter { delegate?.shouldSend($0) ?? false }
            guard !ready.isEmpty else {
                return
            }
            pending.removeAll { ready.contains($0) }
            delegate?.transport(didSend: ready.compactMap(send))
        }
    }

    /// As `CKSyncEngine` does, a fetch from no state is whole: what's reachable, and no deletion.
    func fetchChanges() async {
        guard !failsFetch else {
            delegate?.transportFetchFailed("Offline", lostChanges: false, offline: true)
            return
        }
        let now = reachable()
        let before = delivered
        let lostZones = Set((before ?? [:]).keys.map(\.zone)).subtracting(now.keys.map(\.zone))
        var changed: [SyncZone: [SyncRecord]] = [:]
        var deleted: [SyncZone: [SyncRecordID]] = [:]
        for (id, record) in now where before?[id] != record.changeTag {
            changed[id.zone, default: []].append(record)
        }
        for id in (before ?? [:]).keys where now[id] == nil && (!lostZones.contains(id.zone) || lossArrives != .zoneDeletion) {
            deleted[id.zone, default: []].append(id)
        }
        // As `CKSyncEngine` does, zone deletions come before any zone's records.
        if lossArrives != .recordDeletions {
            for zone in lostZones.sorted(by: { $0.storageKey < $1.storageKey }) {
                delegate?.transport(didDeleteZone: zone, reason: .deleted)
            }
        }
        let shares = shares(of: Array(now.values))
        var changedShares: [SyncRecordID: SyncShareInfo?] = shares.filter { before == nil || deliveredShares[$0.key] != Self.fingerprint($0.value) }
        if before != nil {
            // As its records' deletions do.
            for id in deliveredShares.keys where shares[id] == nil && (!lostZones.contains(id.zone) || lossArrives != .zoneDeletion) {
                changedShares[id] = .some(nil)
            }
        }
        let zones = before == nil ? Set(now.keys.map(\.zone)) : Set(changed.keys).union(deleted.keys).union(changedShares.keys.map(\.zone))
        for zone in zones.sorted(by: { $0.storageKey < $1.storageKey }) {
            delegate?.transport(didFetch: SyncFetchedZone(
                zone: zone,
                changed: ordered(changed[zone] ?? []).map { $0.staged(in: staging) },
                deleted: (deleted[zone] ?? []).sorted(),
                shares: changedShares.filter { $0.key.zone == zone },
                isWhole: before == nil
            ))
            afterDelivering?()
        }
        delivered = now.mapValues { $0.changeTag ?? "" }
        deliveredShares = shares.mapValues(Self.fingerprint)
        delegate?.transport(didUpdateState: Self.encode(delivered ?? [:], shares: deliveredShares))
        delegate?.transportDidFinishFetching(wasWhole: before == nil)
    }

    func resetState() {
        delivered = nil
        deliveredShares = [:]
    }

    /// The records this account reaches, as its shared database names them.
    private func reachable() -> [SyncRecordID: SyncRecord] {
        var reached: [SyncRecordID: SyncRecord] = [:]
        for owner in server.clouds.values where owner !== home {
            for (id, record) in owner.records(sharedWith: account) {
                if case .workspace(let workspace) = id.zone {
                    let zone = SyncZone.shared(owner: owner.ownerName, workspace: workspace)
                    reached[SyncRecordID(zone: zone, name: id.name)] = record.moved(to: zone).seen(by: SyncTestCloud.userRecordName(of: account))
                }
            }
        }
        return reached
    }

    /// The shares of the notes among `records`, as this account takes part in each.
    private func shares(of records: [SyncRecord]) -> [SyncRecordID: SyncShareInfo] {
        var shares: [SyncRecordID: SyncShareInfo] = [:]
        for record in records {
            guard let name = record.shareName, let (owner, _) = owner(of: record.id), let share = owner.shares[name],
                  let permission = owner.permission(of: account, in: share) else {
                continue
            }
            let id = SyncRecordID(zone: record.id.zone, name: name)
            shares[id] = SyncShareInfo(
                id: id,
                access: .init(isOwner: false, permission: permission, canInvite: share.participants[account]?.role == .administrator),
                participantCount: share.participants.values.filter { $0.state != .left }.count,
                byLink: share.publicPermission != nil,
                linkCanEdit: share.publicPermission == .readWrite,
                ownerName: owner.unnamedAccounts.contains(owner.account ?? "") ? nil : owner.userName,
                userName: home.namesItself ? home.userName : nil,
                people: owner.people(of: share, readBy: account, namedToItself: home.namesItself)
            )
        }
        return shares
    }

    private func ordered(_ records: [SyncRecord]) -> [SyncRecord] {
        let sorted = records.sorted { $0.id < $1.id }
        let roots = sorted.filter { $0.shareName != nil }
        let others = sorted.filter { $0.shareName == nil }
        return deliversChildrenFirst ? others + roots : roots + others
    }

    /// What the server says to one change from this account.
    private func send(_ change: SyncPendingChange) -> SyncSendResult? {
        switch change {
        case .saveZone(let zone):
            zoneWrites += 1
            return .zoneSaveFailed(zone, "Only a zone's owner changes it.")
        case .deleteZone:
            zoneWrites += 1
            return .failed(nil, "Only a zone's owner changes it.")
        case .save(let id):
            guard let record = delegate?.record(for: id) else {
                return nil
            }
            let result = save(record)
            if losesReplies, case .saved = result {
                return .failed(id, "Offline", offline: true)
            }
            return result
        case .delete(let id):
            guard let (owner, ownerID) = owner(of: id) else {
                deletions += 1
                return .deleted(id)
            }
            if owner.issuedShares.contains(ownerID) {
                owner.leave(id.name, by: account)
                return .deleted(id)
            }
            deletions += 1
            guard reaches(ownerID.zone, in: owner), owner.record(ownerID) != nil else {
                return .deleted(id)
            }
            guard let share = owner.shareHolding(ownerID), owner.permission(of: account, in: share) == .readWrite else {
                return .permissionDenied(id)
            }
            return owner.delete(ownerID).moved(to: id.zone)
        }
    }

    private func save(_ record: SyncRecord) -> SyncSendResult {
        let id = record.id
        saves += 1
        if let failsSaves {
            return .failed(id, failsSaves)
        }
        guard let (owner, ownerID) = owner(of: id) else {
            return .zoneMissing(id)
        }
        let isNew = owner.record(ownerID) == nil
        if isNew, record.systemFields == nil, record.parent == nil {
            unparentedSaves += 1
        }
        guard reaches(ownerID.zone, in: owner) else {
            return .zoneMissing(id)
        }
        if isNew, record.systemFields != nil {
            return .missingOnServer(id)
        }
        if isNew, record.parent == nil {
            return .permissionDenied(id)
        }
        // A new record joins the share its parent is in; an existing one stays in its own.
        let holder = isNew ? record.parent.map { SyncRecordID(zone: ownerID.zone, name: $0) } : ownerID
        guard let share = holder.flatMap(owner.shareHolding), let permission = owner.permission(of: account, in: share) else {
            return .permissionDenied(id)
        }
        guard permission == .readWrite else {
            var kept = record
            // Its staged copy goes once the send ends.
            kept.content = record.content?.data().map(SyncContent.inline)
            refused.append(kept)
            return .permissionDenied(id)
        }
        return owner.save(record.moved(to: ownerID.zone), by: account).moved(to: id.zone).seen(by: SyncTestCloud.userRecordName(of: account))
    }

    /// Whether `zone` is still in this account's shared database: once it reaches nothing there, the zone leaves it.
    private func reaches(_ zone: SyncZone, in owner: SyncTestCloud) -> Bool {
        owner.records(sharedWith: account).keys.contains { $0.zone == zone }
    }

    /// The database a shared zone's record lives in, and its ID there.
    private func owner(of id: SyncRecordID) -> (SyncTestCloud, SyncRecordID)? {
        guard case .shared(let name, let workspace) = id.zone, let owner = server.cloud(owner: name) else {
            return nil
        }
        return (owner, SyncRecordID(zone: .workspace(workspace), name: id.name))
    }

    private static func fingerprint(_ share: SyncShareInfo) -> String {
        "\(share.access) \(share.participantCount) \(share.byLink) \(share.linkCanEdit) \(share.title ?? "") \(share.ownerName ?? "") \(share.people)"
    }

    /// Rows of zone, name and change tag, then a share's rows, marked as one, with its fingerprint.
    private static func encode(_ delivered: [SyncRecordID: String], shares: [SyncRecordID: String]) -> Data {
        let records = delivered.map { [$0.key.zone.storageKey, $0.key.name, $0.value] }
        let shares = shares.map { ["share", $0.key.zone.storageKey, $0.key.name, $0.value] }
        return (try? JSONEncoder().encode((records + shares).sorted { $0.joined() < $1.joined() })) ?? Data()
    }

    private static func decode(_ state: Data) -> (records: [SyncRecordID: String], shares: [SyncRecordID: String])? {
        guard let rows = try? JSONDecoder().decode([[String]].self, from: state) else {
            return nil
        }
        var delivered: [SyncRecordID: String] = [:]
        var shares: [SyncRecordID: String] = [:]
        for row in rows {
            if row.count == 3, let zone = SyncZone(storageKey: row[0]) {
                delivered[SyncRecordID(zone: zone, name: row[1])] = row[2]
            } else if row.count == 4, row[0] == "share", let zone = SyncZone(storageKey: row[1]) {
                shares[SyncRecordID(zone: zone, name: row[2])] = row[3]
            }
        }
        return (delivered, shares)
    }
}

extension SyncRecord {
    /// The record as a fetch delivers it: content too large to travel inline comes as a file of its own in `staging`.
    func staged(in staging: URL) -> SyncRecord {
        guard case .inline(let data) = content, data.count > SyncFileReader.inlineLimit else {
            return self
        }
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let file = staging.appendingPathComponent(UUID().uuidString)
        try? data.write(to: file)
        var copy = self
        copy.content = .file(file)
        return copy
    }

    /// The same record as another database names it.
    func moved(to zone: SyncZone) -> SyncRecord {
        var moved = SyncRecord(
            id: SyncRecordID(zone: zone, name: id.name),
            type: type,
            payload: payload,
            content: content,
            schemaVersion: schemaVersion,
            editedAt: editedAt,
            systemFields: systemFields,
            serverModifiedAt: serverModifiedAt,
            changeTag: changeTag,
            serverCreatedAt: serverCreatedAt,
            parent: parent,
            shareName: shareName,
            modifiedBy: modifiedBy
        )
        moved.createdBy = createdBy
        return moved
    }

    /// The record as the account whose user record is `reader` reads it, which CloudKit names its own saves' editor as.
    func seen(by reader: String) -> SyncRecord {
        var copy = self
        if modifiedBy == .account(reader) {
            copy.modifiedBy = .thisAccount
        }
        if createdBy == .account(reader) {
            copy.createdBy = .thisAccount
        }
        return copy
    }
}

extension SyncSendResult {
    /// The result as the account whose user record is `reader` reads it (`SyncRecord.seen`).
    func seen(by reader: String) -> SyncSendResult {
        switch self {
        case .saved(let record): .saved(record.seen(by: reader))
        case .conflict(let id, let server): .conflict(id, server: server.seen(by: reader))
        default: self
        }
    }

    /// The result with a conflict's server version downloaded into `staging`, as CloudKit's is.
    func staged(in staging: URL) -> SyncSendResult {
        if case .conflict(let id, let server) = self {
            return .conflict(id, server: server.staged(in: staging))
        }
        return self
    }
}

private extension SyncSendResult {
    /// The result as the database `zone` belongs to names its record.
    func moved(to zone: SyncZone) -> SyncSendResult {
        let id = { (id: SyncRecordID) in SyncRecordID(zone: zone, name: id.name) }
        switch self {
        case .saved(let record): return .saved(record.moved(to: zone))
        case .deleted(let recordID): return .deleted(id(recordID))
        case .conflict(let recordID, let server): return .conflict(id(recordID), server: server.moved(to: zone))
        case .zoneMissing(let recordID): return .zoneMissing(id(recordID))
        case .missingOnServer(let recordID): return .missingOnServer(id(recordID))
        case .tooLarge(let recordID): return .tooLarge(id(recordID))
        case .permissionDenied(let recordID): return .permissionDenied(id(recordID))
        case .failed(let recordID, let message, let offline): return .failed(recordID.map(id), message, offline: offline)
        case .zoneSaved, .zoneDeleted, .zoneSaveFailed: return self
        }
    }
}
