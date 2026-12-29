import Foundation

@testable import MarkneatKit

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
    /// Runs as a send begins, before anything goes, as a slow network holds it.
    var beforeSending: (() async -> Void)?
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
    /// Which of the changes ready to go get sent, the rest waiting, as when the network is lost partway through a send.
    var sendsOnly: ((SyncPendingChange) -> Bool)?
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
        await beforeSending?()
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
        let ready = pending.filter { sendsOnly?($0) ?? true && delegate?.shouldSend($0) ?? false }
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
                    results.append(cloud.save(record).seen(by: cloud.ownerName).staged(in: staging))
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
        // Read up to here: what changes from now on, even while this fetch goes on, the next one brings.
        let reached = cloud.sequence
        reportZoneDeletions(isWhole: isWhole)
        let rank = { (zone: SyncZone) in self.deliversLibraryLast && zone == .library ? 1 : 0 }
        let shares = changedShares(isWhole: isWhole)
        let zones = changedRecords(isWhole: isWhole).merging(shares.mapValues { _ in [] }) { ids, _ in ids }
        for (zone, ids) in zones.sorted(by: { (rank($0.key), $0.key.name) < (rank($1.key), $1.key.name) }) {
            let sorted = ids.sorted()
            let changed = sorted.compactMap { cloud.record($0)?.seen(by: cloud.ownerName).staged(in: staging) }
            delegate?.transport(didFetch: SyncFetchedZone(
                zone: zone,
                changed: ordersDelivery?(changed) ?? changed,
                deleted: sorted.filter { cloud.record($0) == nil },
                shares: shares[zone] ?? [:],
                isWhole: isWhole
            ))
        }
        await afterDelivering?()
        seen = reached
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

    /// The shares changed or ended since the last fetch, by zone, in zones it delivers; a whole fetch brings those there
    /// are.
    private func changedShares(isWhole: Bool) -> [SyncZone: [SyncRecordID: SyncShareInfo?]] {
        let ids = isWhole
            ? cloud.shares.keys.compactMap(cloud.shareID)
            : cloud.shareLog.filter { $0.sequence > seen && !held.contains($0.id.zone) }.map(\.id)
        var shares: [SyncZone: [SyncRecordID: SyncShareInfo?]] = [:]
        for id in ids where cloud.zones.contains(id.zone) {
            shares[id.zone, default: [:]].updateValue(cloud.shareInfo(id.name), forKey: id)
        }
        return shares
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
