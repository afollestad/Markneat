import CloudKit
import Foundation

/// Sync's own look at the server when it asks for a fetch. `CKSyncEngine` fetches only the zones a push marked as changed
/// (`zoneIDsWithUnfetchedServerChanges`), and once it has state, never asks the server what changed otherwise: without a
/// push (missed while Markneat was closed or asleep, or never sent to the Mac whose push token made the change) Sync
/// Now, launching, and a sync an edit starts would fetch nothing, and a deletion would go out over another Mac's edit it
/// never saw. So this reads what changed since its own tokens: the database's zones, then each changed zone's versions,
/// then in full only the records whose version this Mac doesn't already hold, as its own saves.
enum CloudKitServerCheck {
    /// What one zone holds that changed since the check last looked, with the token to look from next.
    struct Zone: Sendable {
        let zone: SyncZone
        var changed: [SyncRecord] = []
        var deleted: [SyncRecordID] = []
        /// Its notes' shares that changed, or ended (`nil`), as a fetch delivers them (`SyncFetchedZone.shares`).
        var shares: [SyncRecordID: SyncShareInfo?] = [:]
        var token: Data?
    }

    /// What changed since the check last looked.
    struct Changes: Sendable {
        /// The library first: its tombstones say which workspaces' zones apply.
        var zones: [Zone] = []
        var deletedZones: [(SyncZone, SyncZoneDeletionReason)] = []
        /// The database's token to look from next, once every changed zone was read; `nil` when one couldn't be, so the
        /// next look names it again.
        var database: Data?
        /// The first error that kept a zone from being read; its zone is left out.
        var error: (any Error)?
        /// Zones left unread for the whole fetch that delivers them (`Listing.zones(holding:)`): those the listing named
        /// as deleted and as changed, and those held from an earlier look that it names again. A remake CloudKit lists as
        /// changed alone isn't among them (`versions`).
        var remade: Set<SyncZone> = []

        /// Whether the account's data was deleted or its encryption reset, which stops sync before anything applies.
        var resetsSync: Bool {
            deletedZones.contains { $0.1 != .deleted }
        }

        /// Whether a zone was made again since its deletion, once every other zone was read. What this Mac knew of the old
        /// one and what the new one holds are settled only by fetching everything again, which a whole fetch, delivering
        /// the zone as it now stands, does as for any zone; reported alone, its deletion would set the workspace aside.
        var fallsShort: Bool {
            !remade.isEmpty && database != nil
        }

        /// The zones deleted to report: all but one made again since, which the whole fetch that follows settles.
        var deletionsToReport: [(SyncZone, SyncZoneDeletionReason)] {
            deletedZones.filter { !remade.contains($0.0) }
        }
    }

    /// A record's version, read without its fields.
    struct Version: Equatable, Sendable {
        let id: SyncRecordID
        let changeTag: String?
    }

    /// What one zone holds that changed since the check last looked, by version alone.
    struct ZoneVersions: Sendable {
        let zone: SyncZone
        var changed: [Version] = []
        var deleted: [SyncRecordID] = []
        /// Its notes' shares, read in full whatever their version: a share's change moves nothing sync agreed on.
        var sharesChanged: [SyncRecordID] = []
        var sharesDeleted: [SyncRecordID] = []
        var token: Data?
        /// Read with no token, as a zone the check never looked at: `changed` is all it holds, and no deletion is listed.
        var isFromStart = false
    }

    /// What changed since the check last looked, by version alone, as `Changes` is in full.
    struct Read: Sendable {
        var zones: [ZoneVersions] = []
        var deletedZones: [(SyncZone, SyncZoneDeletionReason)] = []
        var database: Data?
        var error: (any Error)?
        var remade: Set<SyncZone> = []

        var resetsSync: Bool {
            deletedZones.contains { $0.1 != .deleted }
        }
    }

    /// Where every zone stands now, read without its records' fields, so a check from there brings only what changes
    /// after. Taken before a whole fetch begins, whatever lands between the two is fetched twice rather than never. A
    /// zone that couldn't be read is left without a token: the whole fetch covers it, and the check reads it from the
    /// start once it's listed again.
    @concurrent
    static func baseline(of database: CKDatabase) async throws -> CloudKitTransportState {
        let listed = try await databaseChanges(in: database, since: nil)
        var state = CloudKitTransportState()
        for zone in try await zoneVersions(in: database, zones: listed.zonesToRead.map { ($0, nil) }) where zone.error == nil {
            state.zones[zone.versions.zone.storageKey] = zone.versions.token
        }
        state.database = listed.token.flatMap(CloudKitTransportState.archive)
        return state
    }

    /// What changed since `state`'s tokens, by version. An expired token fails with `CKError.changeTokenExpired`, which
    /// only a whole fetch recovers from. So does the token of a zone deleted and made again between two looks, which
    /// CloudKit lists as changed alone: `Listing.remade` names only a zone listed both ways.
    @concurrent
    static func versions(in database: CKDatabase, since state: CloudKitTransportState) async throws -> Read {
        let listed = try await databaseChanges(in: database, since: CloudKitTransportState.token(state.database))
        let toRead = listed.zones(holding: state.heldZones)
        var read = Read(deletedZones: listed.deleted, remade: toRead.held)
        let zones = toRead.read.map { ($0, state.zones[$0.storageKey]) }
        for zone in try await zoneVersions(in: database, zones: zones) {
            if let error = zone.error {
                if !isGone(error) {
                    read.error = keep(error, over: read.error)
                }
            } else {
                var versions = zone.versions
                versions.isFromStart = state.zones[versions.zone.storageKey] == nil
                read.zones.append(versions)
            }
        }
        read.database = read.error == nil ? listed.token.flatMap(CloudKitTransportState.archive) : nil
        return read
    }

    /// The records `ids` name as the server holds them now, their assets staged into `staging`, each with its result.
    @concurrent
    static func records(_ ids: [SyncRecordID], in database: CKDatabase, staging: URL) async throws -> [SyncRecordID: Result<SyncRecord, any Error>] {
        var fetched: [SyncRecordID: Result<SyncRecord, any Error>] = [:]
        do {
            _ = try await batched(ids) { batch in
                fetched.merge(try await recordBatch(batch, in: database, staging: staging)) { $1 }
            }
        } catch {
            discard(fetched.values.compactMap { try? $0.get() })
            throw error
        }
        return fetched
    }

    /// What the shares `ids` name say now, each with its result: `nil` for one gone, or in a zone Markneat never writes.
    @concurrent
    static func shares(_ ids: [SyncRecordID], in database: CKDatabase) async throws -> [SyncRecordID: Result<SyncShareInfo?, any Error>] {
        let scope = database.databaseScope
        var read: [SyncRecordID: Result<SyncShareInfo?, any Error>] = [:]
        _ = try await batched(ids) { batch in
            try Task.checkCancellation()
            let results = try await database.configuredWith(configuration: configuration) { database in
                try await database.records(for: batch.map(CloudKitRecords.recordID))
            }
            for id in batch {
                read[id] = results[CloudKitRecords.recordID(id)].map { shareResult($0, scope: scope) } ?? .failure(CKError(.partialFailure))
            }
        }
        return read
    }

    /// A fetched share's result as `shares` gives it.
    static func shareResult(_ result: Result<CKRecord, any Error>, scope: CKDatabase.Scope) -> Result<SyncShareInfo?, any Error> {
        switch result {
        case .success(let record):
            .success((record as? CKShare).flatMap { CloudKitRecords.shareInfo($0, scope: scope) })
        case .failure(let error) where (error as? CKError)?.code == .unknownItem:
            .success(nil)
        case .failure(let error):
            .failure(error)
        }
    }

    /// Reads `items` a batch of at most `limit` at a time, in order, and returns each batch's result. CloudKit takes only
    /// so many items in one operation (400 records by its own account, which says the limit can change, and 400 zones
    /// when tried) and refuses a larger one whole (`CKError.limitExceeded`): read in one operation, the starting point of
    /// a library of that many workspaces would be refused every time, as would a check once that many had changed. A
    /// batch refused so is halved and read again, as CloudKit asks, the rest at that size; one item refused alone fails
    /// the read.
    static func batched<Item, Output>(
        _ items: [Item],
        limit: Int = CloudKitRecords.batchItemLimit,
        _ read: ([Item]) async throws -> Output
    ) async throws -> [Output] {
        var outputs: [Output] = []
        var size = max(limit, 1)
        var start = 0
        while start < items.count {
            let batch = Array(items[start..<min(start + size, items.count)])
            do {
                outputs.append(try await read(batch))
                start += batch.count
            } catch {
                guard (error as? CKError)?.code == .limitExceeded, batch.count > 1 else {
                    throw error
                }
                size = (batch.count + 1) / 2
            }
        }
        return outputs
    }

    /// `read` with the deletions a workspace zone read from the start couldn't list: what this Mac synced of it (`synced`)
    /// that its complete listing lacks went since, as another Mac deleted it. The library's records are left alone: its
    /// tombstones settle withdrawals only through a whole fetch.
    static func completing(_ read: Read, synced: (SyncZone) -> Set<SyncRecordID>) -> Read {
        var read = read
        for index in read.zones.indices where read.zones[index].isFromStart {
            guard case .workspace = read.zones[index].zone else {
                continue
            }
            let listed = Set(read.zones[index].changed.map(\.id)).union(read.zones[index].deleted)
            read.zones[index].deleted += synced(read.zones[index].zone).subtracting(listed).sorted()
        }
        return read
    }

    /// The records of `read` to fetch in full: those whose version isn't the one this Mac agreed on (`agreed`); none when
    /// sync stops (`resetsSync`). A zone read from the start brings its workspace's own record whatever its tag: tags are
    /// small counters, so a zone made again can reuse the old one's, and only creation times tell (`WorkspaceSync.isMadeAgain`).
    static func wanted(_ read: Read, agreed: (SyncRecordID) -> String?) -> [SyncRecordID] {
        guard !read.resetsSync else {
            return []
        }
        return read.zones.flatMap { zone in
            let always = zone.isFromStart ? SyncRecordID.workspaceName : nil
            return zone.changed.filter { $0.changeTag == nil || agreed($0.id) != $0.changeTag || $0.id.name == always }.map(\.id)
        }
    }

    /// `read` in full: each zone's changed versions as `fetched` holds them, leaving out those it doesn't, which this Mac
    /// already holds, and those deleted since, with their zone or alone, which the next look reports; and its shares as
    /// `shares` holds them. A zone with a record or share that couldn't be fetched is left out, its token where it was.
    /// When sync stops, no zone is delivered.
    static func changes(
        _ read: Read,
        fetched: [SyncRecordID: Result<SyncRecord, any Error>],
        shares: [SyncRecordID: Result<SyncShareInfo?, any Error>] = [:]
    ) -> Changes {
        var changes = Changes(deletedZones: read.deletedZones, error: read.error, remade: read.remade)
        for versions in read.zones where !read.resetsSync {
            var zone = Zone(zone: versions.zone, deleted: versions.deleted, token: versions.token)
            var failure: (any Error)?
            for id in versions.sharesDeleted {
                zone.shares[id] = .some(nil)
            }
            for id in versions.sharesChanged {
                switch shares[id] {
                case .success(let share)?:
                    zone.shares[id] = .some(share)
                case .failure(let error)?:
                    failure = failure ?? error
                case nil:
                    break
                }
            }
            for version in versions.changed {
                switch fetched[version.id] {
                case .success(let record)?:
                    zone.changed.append(record)
                case .failure(let error)? where isGone(error) || (error as? CKError)?.code == .unknownItem:
                    break
                case .failure(let error)?:
                    failure = failure ?? error
                case nil:
                    break
                }
            }
            if let failure {
                changes.error = changes.error ?? failure
                discard(zone)
            } else {
                changes.zones.append(zone)
            }
        }
        changes.database = changes.error == nil && !read.resetsSync ? read.database : nil
        return changes
    }

    /// Removes the copies `zone`'s assets were staged as, for changes that won't be delivered.
    static func discard(_ zone: Zone) {
        discard(zone.changed)
    }

    static func discard(_ records: [SyncRecord]) {
        for record in records {
            if case .file(let url) = record.content {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Sync waits on the check, so it never runs as the discretionary work CloudKit's defaults can put off on battery.
    private static var configuration: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        return configuration
    }

    /// The error a read that failed in more than one zone reports: the first, unless a later one is an expired token, which
    /// alone starts the check over (`CloudKitSyncTransport.checkFailed`).
    static func keep(_ error: any Error, over earlier: (any Error)?) -> any Error {
        guard let earlier, (error as? CKError)?.code != .changeTokenExpired else {
            return error
        }
        return earlier
    }

    private static func isGone(_ error: any Error) -> Bool {
        [.zoneNotFound, .userDeletedZone].contains((error as? CKError)?.code)
    }

    /// The zones the database's changes named, page by page: every deletion, as a purge stops sync even when the zone was
    /// made again since, and every zone there to read once the pages end, the library first. A zone changed after, or
    /// alongside, its deletion was made again (`remade`).
    struct Listing {
        private var changed: [SyncZone] = []
        private(set) var deleted: [(SyncZone, SyncZoneDeletionReason)] = []
        /// Zones changed after, or alongside, their deletion.
        private(set) var remade: Set<SyncZone> = []
        var token: CKServerChangeToken?

        mutating func add(changed modified: [SyncZone], deleted removed: [(SyncZone, SyncZoneDeletionReason)]) {
            for (zone, reason) in removed {
                changed.removeAll { $0 == zone }
                remade.remove(zone)
                deleted.removeAll { $0.0 == zone }
                deleted.append((zone, reason))
            }
            for zone in modified where !changed.contains(zone) {
                if deleted.contains(where: { $0.0 == zone }) {
                    remade.insert(zone)
                }
                changed.append(zone)
            }
        }

        var zonesToRead: [SyncZone] {
            changed.filter { $0 == .library } + changed.filter { $0 != .library }
        }

        /// The zones to read, and those held back: made again now, or still waiting from before (`held`) for the whole
        /// fetch that delivers them (`CloudKitTransportState.remade`).
        func zones(holding held: Set<SyncZone>) -> (read: [SyncZone], held: Set<SyncZone>) {
            let holding = remade.union(held.intersection(changed))
            return (zonesToRead.filter { !holding.contains($0) }, holding)
        }
    }

    // MARK: - Operations

    /// The database's zones changed or deleted since `token`, Markneat's alone.
    private static func databaseChanges(in database: CKDatabase, since token: CKServerChangeToken?) async throws -> Listing {
        var listing = Listing(token: token)
        var moreComing = true
        while moreComing {
            try Task.checkCancellation()
            let token = listing.token
            let page = try await database.configuredWith(configuration: configuration) { database in
                try await database.databaseChanges(since: token)
            }
            let scope = database.databaseScope
            listing.add(
                changed: page.modifications.compactMap { CloudKitRecords.zone($0.zoneID, scope: scope) },
                deleted: page.deletions.compactMap { CloudKitRecords.zoneDeletion($0.zoneID, reason: $0.reason, scope: scope) }
            )
            listing.token = page.changeToken
            moreComing = page.moreComing
        }
        return listing
    }

    struct ZoneResult {
        var versions: ZoneVersions
        var error: (any Error)?
    }

    /// How many zones the check reads in one operation: about as many as the engine reads in one of its own (on macOS
    /// 27). CloudKit answers for all of an operation's zones at once and gives a request 60 seconds, and only a refusal
    /// for size is halved (`batched`), so an operation naming more zones than it answers in time would fail every sync.
    static let zoneBatchLimit = 10

    /// Each of `zones`' records changed since its token, by version: their fields are left on the server. Every zone comes
    /// back, in the order given, its error with it when it couldn't be read.
    private static func zoneVersions(in database: CKDatabase, zones: [(SyncZone, Data?)]) async throws -> [ZoneResult] {
        try await batched(zones, limit: zoneBatchLimit) { try await zoneVersionBatch(in: database, zones: $0) }.flatMap(\.self)
    }

    /// `zoneVersions` for the zones one operation takes.
    private static func zoneVersionBatch(in database: CKDatabase, zones: [(SyncZone, Data?)]) async throws -> [ZoneResult] {
        try Task.checkCancellation()
        let collector = CloudKitZoneCollector(zones: zones.map(\.0), scope: database.databaseScope)
        var configurations: [CKRecordZone.ID: CKFetchRecordZoneChangesOperation.ZoneConfiguration] = [:]
        for (zone, token) in zones {
            configurations[CloudKitRecords.zoneID(zone)] = CKFetchRecordZoneChangesOperation.ZoneConfiguration(
                previousServerChangeToken: CloudKitTransportState.token(token),
                desiredKeys: []
            )
        }
        let operation = CKFetchRecordZoneChangesOperation(
            recordZoneIDs: zones.map { CloudKitRecords.zoneID($0.0) },
            configurationsByRecordZoneID: configurations
        )
        operation.fetchAllChanges = true
        operation.configuration = configuration
        operation.recordWasChangedBlock = { id, result in
            collector.changed(id, result.map { ($0.recordType, $0.recordChangeTag) })
        }
        operation.recordWithIDWasDeletedBlock = { id, type in
            collector.deleted(id, type: type)
        }
        operation.recordZoneFetchResultBlock = { zoneID, result in
            // Every change was asked for, so a zone ends read through; one that says more is coming is read again.
            collector.finished(zoneID, result.flatMap { ended in
                ended.moreComing ? .failure(CKError(.partialFailure)) : .success(CloudKitTransportState.archive(ended.serverChangeToken))
            })
        }
        let ended: Result<Void, any Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                operation.fetchRecordZoneChangesResultBlock = { result in
                    continuation.resume(returning: result)
                }
                database.add(operation)
            }
        } onCancel: {
            operation.cancel()
        }
        // A zone that failed can fail the operation too, as a partial failure or with the error of a zone that's gone,
        // its error kept with its zone; any other failure is the operation's own, and leaves every zone unread.
        if case .failure(let error) = ended, ![.partialFailure, .zoneNotFound, .userDeletedZone].contains((error as? CKError)?.code) {
            throw error
        }
        return collector.results(ending: ended)
    }

    private static func recordBatch(
        _ ids: [SyncRecordID],
        in database: CKDatabase,
        staging: URL
    ) async throws -> [SyncRecordID: Result<SyncRecord, any Error>] {
        try Task.checkCancellation()
        let scope = database.databaseScope
        let collector = CloudKitRecordCollector(ids: ids, scope: scope)
        let operation = CKFetchRecordsOperation(recordIDs: ids.map(CloudKitRecords.recordID))
        operation.configuration = configuration
        operation.perRecordResultBlock = { id, result in
            // The asset is copied now: the operation removes its own copy once it ends.
            collector.fetched(id, result.map { CloudKitRecords.syncRecord($0, scope: scope, staging: staging) })
        }
        let ended: Result<Void, any Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                operation.fetchRecordsResultBlock = { result in
                    continuation.resume(returning: result)
                }
                database.add(operation)
            }
        } onCancel: {
            operation.cancel()
        }
        if case .failure(let error) = ended, (error as? CKError)?.code != .partialFailure, !isGone(error) {
            discard(collector.results().values.compactMap { try? $0.get() })
            throw error
        }
        return collector.results(ending: ended)
    }
}
