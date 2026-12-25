import CloudKit
import Foundation

/// What a zone-changes operation reports, from whichever queue it calls on, by zone. A zone whose fetch never reported
/// completing counts as failed.
final class CloudKitZoneCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let order: [SyncZone]
    private let scope: CKDatabase.Scope
    private var words: [SyncZone: CloudKitLatestWords<CloudKitServerCheck.Version>] = [:]
    private var shares: [SyncZone: CloudKitLatestWords<SyncRecordID>] = [:]
    private var tokens: [SyncZone: Data?] = [:]
    private var errors: [SyncZone: any Error] = [:]

    init(zones: [SyncZone], scope: CKDatabase.Scope) {
        order = zones
        self.scope = scope
        for zone in zones {
            words[zone] = CloudKitLatestWords()
            shares[zone] = CloudKitLatestWords()
        }
    }

    /// The latest word on each record wins. A share is kept apart from the zone's records (`CloudKitRecords.isShare`).
    func changed(_ id: CKRecord.ID, _ read: Result<(type: CKRecord.RecordType, changeTag: String?), any Error>) {
        guard let syncID = CloudKitRecords.syncID(id, scope: scope) else {
            return
        }
        lock.withLock {
            switch read {
            case .success(let version) where CloudKitRecords.isShare(version.type):
                shares[syncID.zone]?.change(syncID, to: syncID)
            case .success(let version):
                words[syncID.zone]?.change(syncID, to: CloudKitServerCheck.Version(id: syncID, changeTag: version.changeTag))
            case .failure(let error):
                // A record that couldn't be read fails its zone, whose token then stays where it was.
                errors[syncID.zone] = errors[syncID.zone] ?? error
            }
        }
    }

    func deleted(_ id: CKRecord.ID, type: CKRecord.RecordType) {
        guard let syncID = CloudKitRecords.syncID(id, scope: scope) else {
            return
        }
        lock.withLock {
            if CloudKitRecords.isShare(type) {
                shares[syncID.zone]?.delete(syncID)
            } else {
                words[syncID.zone]?.delete(syncID)
            }
        }
    }

    func finished(_ zoneID: CKRecordZone.ID, _ result: Result<Data?, any Error>) {
        guard let zone = CloudKitRecords.zone(zoneID, scope: scope) else {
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
                        sharesChanged: shares[zone]?.changed ?? [],
                        sharesDeleted: shares[zone]?.deleted ?? [],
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
    private let scope: CKDatabase.Scope
    private var fetched: [SyncRecordID: Result<SyncRecord, any Error>] = [:]

    init(ids: [SyncRecordID], scope: CKDatabase.Scope) {
        self.ids = ids
        self.scope = scope
    }

    /// `nil` for a record sync doesn't read (`CloudKitRecords.syncRecord`), taken as gone.
    func fetched(_ id: CKRecord.ID, _ result: Result<SyncRecord?, any Error>) {
        guard let syncID = CloudKitRecords.syncID(id, scope: scope) else {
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
