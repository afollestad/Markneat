import Foundation

/// One fetch's changes as `CKSyncEngine` reports them, piece by piece, assembled into what `SyncTransport` promises: a
/// zone delivered only once its fetch completed, the engine's state held until the fetch ends, and a fetch from no
/// state counted whole only when every zone it named arrived complete.
///
/// Kept apart from `CloudKitSyncTransport` so it can be tested: the engine's events can't be made outside CloudKit.
struct CloudKitFetchAssembly {
    /// How a fetch ended.
    struct Outcome: Equatable {
        /// A whole fetch's zones, delivered only once all arrived complete, so one that fails, or reports a zone twice,
        /// applies none of them: a whole zone reads what it lacks as deleted.
        var zones: [SyncFetchedZone] = []
        /// The engine's latest state, to report now that what it covers is delivered.
        let state: Data?
        let wasWhole: Bool
        /// Whether changes it fetched were dropped undelivered, which only a fetch from the start brings back, since the
        /// engine's tokens may have moved past them.
        let lostChanges: Bool
        /// Whether all it dropped was dropped for the network, as zones that failed for it, none left unfinished, so a
        /// refetch it cut short waits for the network rather than for Sync Now.
        var offline = false
        /// Whether something failed for a reason other than the network (`CloudKitFetchAssembly.failedOtherwise`).
        var failedOtherwise = false

        /// Removes the copies its zones' assets were staged as, for an outcome that won't be delivered.
        func discard() {
            zones.forEach { CloudKitServerCheck.discard($0.changed) }
        }
    }

    let isWhole: Bool
    /// Each zone fetched but not yet complete.
    private var zones: [SyncZone: CloudKitLatestWords<SyncRecord>] = [:]
    private var shares: [SyncZone: [SyncRecordID: SyncShareInfo?]] = [:]
    /// The zones the database's changes named, every one of which a whole fetch must deliver.
    private var named: Set<SyncZone> = []
    private var delivered: Set<SyncZone> = []
    /// A whole fetch's completed zones, held for `Outcome.zones`.
    private var completed: [SyncFetchedZone] = []
    private var failed = false
    /// Whether a zone failed for the network (`finish(_:failed:offline:)`), and whether anything failed for another
    /// reason, as a zone made again or delivered twice.
    private var failedOffline = false
    private(set) var failedOtherwise = false
    /// Zones an incremental fetch found deleted and made again, whose records it leaves for the whole fetch it falls
    /// short to (`databaseChanged`).
    private(set) var remade: Set<SyncZone> = []
    /// Zones an earlier fetch found made again, which an incremental fetch delivers nothing of either; the transport keeps
    /// sync's fetches failed meanwhile (`CloudKitSyncTransport.fetchChanges`).
    private let held: Set<SyncZone>
    /// Zones the database's changes listed as deleted so far, so one changed in a later page was made again too.
    private var deletedHere: Set<SyncZone> = []
    /// The engine's latest state.
    var state: Data?
    /// How many of the engine's fetches this joins, begun and not yet ended; the SDK promises one end for each begin. A
    /// fresh engine schedules one of its own as it starts, which runs alongside the one sync asks for, so the two are
    /// one fetch, ending when both have.
    private var open = 0
    /// Whether a fetch sync asked for ended among those joined, so this one is sync's whichever ends last. Without one,
    /// it's the engine's own, never taken as whole: ending while sync's call is out doesn't make it that call's.
    private(set) var isAsked = false

    /// `held` names zones found made again before (`CloudKitTransportState.remade`), still waiting for a whole fetch.
    init(isWhole: Bool, holding held: Set<SyncZone> = []) {
        self.isWhole = isWhole
        self.held = isWhole ? [] : held
    }

    /// A fetch the engine began, joined to this one.
    mutating func join() {
        open += 1
    }

    /// A fetch the engine ended, `asked` when sync asked for it; whether this one ends with it, none it joined still open.
    mutating func leave(asked: Bool) -> Bool {
        open = max(open - 1, 0)
        isAsked = isAsked || asked
        return open == 0
    }

    mutating func name(_ zone: SyncZone) {
        named.insert(zone)
    }

    /// The database's changes, as the engine lists them: the zones changed are named, and the deletions to report come
    /// back. In an incremental fetch, a zone both deleted and changed was made again: what this Mac knew of the old one
    /// and what the new one holds are settled only by a whole fetch, so this one falls short, neither reporting the
    /// deletion, which would set the workspace aside, nor delivering the zone's records over the old one's (`remade`). A
    /// whole fetch delivers each zone as it stands, whatever was said of it.
    mutating func databaseChanged(
        changed: [SyncZone],
        deleted: [(SyncZone, SyncZoneDeletionReason)]
    ) -> [(SyncZone, SyncZoneDeletionReason)] {
        changed.forEach { name($0) }
        guard !isWhole else {
            return deleted
        }
        // One deleted in an earlier page has had its deletion reported, which falling short holds for the whole fetch.
        deletedHere.formUnion(deleted.filter { $0.1 == .deleted }.map(\.0))
        let remakes = deletedHere.intersection(changed)
        guard !remakes.isEmpty else {
            return deleted
        }
        remade.formUnion(remakes)
        failed = true
        failedOtherwise = true
        return deleted.filter { !remakes.contains($0.0) }
    }

    /// A zone's fetch began; one that ends with no changes still delivers, empty. A whole zone arrives once: a second,
    /// partial delivery would read what it lacks as deleted, so the fetch falls short instead.
    mutating func begin(_ zone: SyncZone) {
        guard zones[zone] == nil else {
            return
        }
        if isWhole, delivered.contains(zone) {
            failed = true
            failedOtherwise = true
            return
        }
        zones[zone] = CloudKitLatestWords()
    }

    /// The latest word on each record wins, should the engine report one twice; the copy staged for a version replaced
    /// goes, as does that of one in a zone refused a second delivery.
    mutating func changed(_ record: SyncRecord) {
        let zone = record.id.zone
        begin(zone)
        guard zones[zone] != nil else {
            CloudKitServerCheck.discard([record])
            return
        }
        if let replaced = zones[zone]?.change(record.id, to: record) {
            CloudKitServerCheck.discard([replaced])
        }
    }

    /// The latest word on each share wins, as on each record.
    mutating func shareChanged(_ id: SyncRecordID, to share: SyncShareInfo?) {
        begin(id.zone)
        if zones[id.zone] != nil {
            shares[id.zone, default: [:]].updateValue(share, forKey: id)
        }
    }

    mutating func deleted(_ id: SyncRecordID) {
        begin(id.zone)
        if let replaced = zones[id.zone]?.delete(id) {
            CloudKitServerCheck.discard([replaced])
        }
    }

    /// The zone to deliver now that its fetch completed; `nil` when it failed, which drops what it held, or never began
    /// here, as one begun before a failed fetch was dropped, which would arrive incomplete. A whole fetch's zones wait for the
    /// end instead (`Outcome.zones`).
    /// `offline` when the zone failed for the network.
    mutating func finish(_ zone: SyncZone, failed zoneFailed: Bool, offline: Bool = false) -> SyncFetchedZone? {
        let shares = shares.removeValue(forKey: zone) ?? [:]
        guard let words = zones.removeValue(forKey: zone) else {
            failed = true
            if zoneFailed, offline {
                failedOffline = true
            } else {
                failedOtherwise = true
            }
            return nil
        }
        guard !zoneFailed else {
            failed = true
            if offline {
                failedOffline = true
            } else {
                failedOtherwise = true
            }
            CloudKitServerCheck.discard(words.changed)
            return nil
        }
        guard !remade.contains(zone), !held.contains(zone) else {
            CloudKitServerCheck.discard(words.changed)
            return nil
        }
        let fetched = SyncFetchedZone(zone: zone, changed: words.changed, deleted: words.deleted, shares: shares, isWhole: isWhole)
        delivered.insert(zone)
        guard !isWhole else {
            completed.append(fetched)
            return nil
        }
        return fetched
    }

    /// Removes the copies every asset it holds was staged as, for a fetch dropped before it ends (`finish`).
    func discard() {
        zones.values.forEach { CloudKitServerCheck.discard($0.changed) }
        completed.forEach { CloudKitServerCheck.discard($0.changed) }
    }

    /// Whether ending the fetch here, unfinished, drops changes the engine may be past: a zone's that began, or a whole
    /// fetch's once the account's zones were named. One that ended before either fetches the same next time.
    var dropsChangesIfAbandoned: Bool {
        failed || !zones.isEmpty || !delivered.isEmpty || (isWhole && !named.isEmpty)
    }

    /// The fetch ended. Changes pushed while it ran may wait for the next fetch; a whole one is complete all the same
    /// once each zone it named arrived, since none it leaves out still exists. What it drops undelivered, a zone left
    /// unfinished or a whole fetch's that fell short, has its staged copies removed.
    func finish() -> Outcome {
        let lost = failed || !zones.isEmpty
        let complete = !lost && named.isSubset(of: delivered)
        zones.values.forEach { CloudKitServerCheck.discard($0.changed) }
        if !complete {
            completed.forEach { CloudKitServerCheck.discard($0.changed) }
        }
        // The library first: its tombstones say which workspaces' zones apply, and a whole fetch's zones otherwise come in
        // whatever order they finished.
        let ordered = completed.filter { $0.zone == .library } + completed.filter { $0.zone != .library }
        var outcome = Outcome(
            zones: complete ? ordered : [],
            state: state,
            wasWhole: isWhole && complete,
            lostChanges: lost || (isWhole && !complete)
        )
        outcome.offline = failedOffline && !failedOtherwise && zones.isEmpty
        outcome.failedOtherwise = failedOtherwise
        return outcome
    }
}
