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
        /// Zones deleted and made again since the check last looked, left unread (`Listing`).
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
            state.zones[zone.versions.zone.name] = zone.versions.token
        }
        state.database = listed.token.flatMap(CloudKitTransportState.archive)
        return state
    }

    /// What changed since `state`'s tokens, by version. An expired token fails with `CKError.changeTokenExpired`, which
    /// only a whole fetch recovers from.
    @concurrent
    static func versions(in database: CKDatabase, since state: CloudKitTransportState) async throws -> Read {
        let listed = try await databaseChanges(in: database, since: CloudKitTransportState.token(state.database))
        let toRead = listed.zones(holding: state.heldZones)
        var read = Read(deletedZones: listed.deleted, remade: toRead.held)
        let zones = toRead.read.map { ($0, state.zones[$0.name]) }
        for zone in try await zoneVersions(in: database, zones: zones) {
            if let error = zone.error {
                if !isGone(error) {
                    read.error = keep(error, over: read.error)
                }
            } else {
                var versions = zone.versions
                versions.isFromStart = state.zones[versions.zone.name] == nil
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
        for start in stride(from: 0, to: ids.count, by: CloudKitRecords.batchItemLimit) {
            let batch = Array(ids[start..<min(start + CloudKitRecords.batchItemLimit, ids.count)])
            do {
                fetched.merge(try await recordBatch(batch, in: database, staging: staging)) { $1 }
            } catch {
                discard(fetched.values.compactMap { try? $0.get() })
                throw error
            }
        }
        return fetched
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
    /// already holds, and those deleted since, with their zone or alone, which the next look reports. A zone with a
    /// record that couldn't be fetched is left out, its token where it was. When sync stops, no zone is delivered.
    static func changes(_ read: Read, fetched: [SyncRecordID: Result<SyncRecord, any Error>]) -> Changes {
        var changes = Changes(deletedZones: read.deletedZones, error: read.error, remade: read.remade)
        for versions in read.zones where !read.resetsSync {
            var zone = Zone(zone: versions.zone, deleted: versions.deleted, token: versions.token)
            var failure: (any Error)?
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
            listing.add(
                changed: page.modifications.compactMap { SyncZone(name: $0.zoneID.zoneName) },
                deleted: page.deletions.compactMap { deletion in
                    SyncZone(name: deletion.zoneID.zoneName).map { ($0, CloudKitSendResults.reason(deletion.reason)) }
                }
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

    /// Each of `zones`' records changed since its token, by version: their fields are left on the server. Every zone comes
    /// back, its error with it when it couldn't be read.
    private static func zoneVersions(in database: CKDatabase, zones: [(SyncZone, Data?)]) async throws -> [ZoneResult] {
        guard !zones.isEmpty else {
            return []
        }
        try Task.checkCancellation()
        let collector = CloudKitZoneCollector(zones: zones.map(\.0))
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
            collector.changed(id, result.map(\.recordChangeTag))
        }
        operation.recordWithIDWasDeletedBlock = { id, _ in
            collector.deleted(id)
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
        // A zone that failed fails the operation as a whole, its error kept with its zone; any other failure is the
        // operation's own, and leaves every zone unread.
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
        let collector = CloudKitRecordCollector(ids: ids)
        let operation = CKFetchRecordsOperation(recordIDs: ids.map(CloudKitRecords.recordID))
        operation.configuration = configuration
        operation.perRecordResultBlock = { id, result in
            // The asset is copied now: the operation removes its own copy once it ends.
            collector.fetched(id, result.map { CloudKitRecords.syncRecord($0, staging: staging) })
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

/// What a zone-changes operation reports, from whichever queue it calls on, by zone. A zone whose fetch never reported
/// completing counts as failed.
final class CloudKitZoneCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let order: [SyncZone]
    private var words: [SyncZone: CloudKitLatestWords<CloudKitServerCheck.Version>] = [:]
    private var tokens: [SyncZone: Data?] = [:]
    private var errors: [SyncZone: any Error] = [:]

    init(zones: [SyncZone]) {
        order = zones
        for zone in zones {
            words[zone] = CloudKitLatestWords()
        }
    }

    /// The latest word on each record wins.
    func changed(_ id: CKRecord.ID, _ changeTag: Result<String?, any Error>) {
        guard let syncID = CloudKitRecords.syncID(id) else {
            return
        }
        lock.withLock {
            switch changeTag {
            case .success(let tag):
                words[syncID.zone]?.change(syncID, to: CloudKitServerCheck.Version(id: syncID, changeTag: tag))
            case .failure(let error):
                // A record that couldn't be read fails its zone, whose token then stays where it was.
                errors[syncID.zone] = errors[syncID.zone] ?? error
            }
        }
    }

    func deleted(_ id: CKRecord.ID) {
        guard let syncID = CloudKitRecords.syncID(id) else {
            return
        }
        lock.withLock {
            _ = words[syncID.zone]?.delete(syncID)
        }
    }

    func finished(_ zoneID: CKRecordZone.ID, _ result: Result<Data?, any Error>) {
        guard let zone = SyncZone(name: zoneID.zoneName) else {
            return
        }
        lock.withLock {
            switch result {
            case .success(let token):
                tokens[zone] = token
            case .failure(let error):
                errors[zone] = errors[zone] ?? error
            }
        }
    }

    /// Each zone's versions, or why it couldn't be read. The operation's own error goes to a zone that never reported
    /// completing when no other zone could be the one it names, as CloudKit can end on a zone gone without reporting the
    /// zone itself: that zone is the only one unreported, and no other reported an error of its own.
    func results(ending ended: Result<Void, any Error> = .success(())) -> [CloudKitServerCheck.ZoneResult] {
        lock.withLock {
            let unfinished = order.filter { tokens[$0] == nil && errors[$0] == nil }
            var operationError: (any Error)?
            if case .failure(let error) = ended, unfinished.count == 1, errors.isEmpty {
                operationError = error
            }
            return order.compactMap { zone in
                words[zone].map { words in
                    let error = errors[zone] ?? (tokens[zone] == nil ? operationError ?? CKError(.partialFailure) : nil)
                    let versions = CloudKitServerCheck.ZoneVersions(
                        zone: zone,
                        changed: words.changed,
                        deleted: words.deleted,
                        token: tokens[zone] ?? nil
                    )
                    return CloudKitServerCheck.ZoneResult(versions: versions, error: error)
                }
            }
        }
    }
}

/// What a records operation reports, from whichever queue it calls on: every record asked for has a result.
final class CloudKitRecordCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let ids: [SyncRecordID]
    private var fetched: [SyncRecordID: Result<SyncRecord, any Error>] = [:]

    init(ids: [SyncRecordID]) {
        self.ids = ids
    }

    /// `nil` for a record in a zone Markneat never writes, which it never asks for.
    func fetched(_ id: CKRecord.ID, _ result: Result<SyncRecord?, any Error>) {
        guard let syncID = CloudKitRecords.syncID(id) else {
            return
        }
        lock.withLock {
            if case .success(let earlier)? = fetched[syncID] {
                CloudKitServerCheck.discard([earlier])
            }
            fetched[syncID] = result.flatMap { $0.map(Result.success) ?? .failure(CKError(.unknownItem)) }
        }
    }

    /// Each record's result. One never reported fails, as gone when the operation itself ended on its zone gone and no
    /// other zone could be the one that error names: every record unreported, and every one that failed other than as
    /// unknown (which shows its zone is there), is in one zone. Taken for gone, a record is left out and its zone's
    /// token moves past it.
    func results(ending ended: Result<Void, any Error> = .success(())) -> [SyncRecordID: Result<SyncRecord, any Error>] {
        lock.withLock {
            var results = fetched
            let unreported = ids.filter { results[$0] == nil }
            var missing: any Error = CKError(.partialFailure)
            if case .failure(let error) = ended, [.zoneNotFound, .userDeletedZone].contains((error as? CKError)?.code) {
                let failed = results.compactMap { id, result -> SyncZone? in
                    if case .failure(let error) = result, (error as? CKError)?.code != .unknownItem { id.zone } else { nil }
                }
                if Set(unreported.map(\.zone) + failed).count == 1 {
                    missing = error
                }
            }
            for id in unreported {
                results[id] = .failure(missing)
            }
            return results
        }
    }
}
