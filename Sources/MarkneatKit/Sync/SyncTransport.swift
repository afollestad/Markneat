import Foundation

/// What sync asks the transport to send. Records are built only when the transport is ready to send them
/// (`SyncTransportDelegate.record(for:)`), from what this Mac holds then.
enum SyncPendingChange: Hashable, Sendable {
    case saveZone(SyncZone)
    case save(SyncRecordID)
    case delete(SyncRecordID)
    case deleteZone(SyncZone)

    var zone: SyncZone {
        switch self {
        case .saveZone(let zone), .deleteZone(let zone): zone
        case .save(let id), .delete(let id): id.zone
        }
    }
}

/// Why a zone disappeared from the server.
enum SyncZoneDeletionReason: Hashable, Sendable {
    /// Markneat deleted it, on some Mac; or, for another person's zone, it left the shared database
    /// (`CloudKitRecords.zoneDeletion`).
    case deleted
    /// The account's owner deleted Markneat's data in System Settings.
    case purged
    /// The account's owner reset their end-to-end encrypted data.
    case encryptedDataReset
}

/// How sending one record went.
enum SyncSendResult: Sendable {
    /// Saved; the record carries the server's new version and modification time.
    case saved(SyncRecord)
    /// Deleted, or already gone.
    case deleted(SyncRecordID)
    case zoneSaved(SyncZone)
    /// Refused, as for a full quota: its records wait too, rather than each queuing the zone again, until Sync Now or,
    /// should the engine retry a passing refusal, the zone's save.
    case zoneSaveFailed(SyncZone, String)
    /// Deleted, or already gone; otherwise the deletion would be queued again on every connection.
    case zoneDeleted(SyncZone)
    /// Another Mac saved first; this is the server's record.
    case conflict(SyncRecordID, server: SyncRecord)
    case zoneMissing(SyncRecordID)
    /// The server no longer has the record this save expected.
    case missingOnServer(SyncRecordID)
    case tooLarge(SyncRecordID)
    /// Refused because this account may no longer change another person's note, as when they made its share view only.
    case permissionDenied(SyncRecordID)
    /// Worth trying again later: the network (`offline`), a quota, a busy server.
    case failed(SyncRecordID?, String, offline: Bool = false)

    /// The record this result is about, if one.
    var recordID: SyncRecordID? {
        switch self {
        case .saved(let record): record.id
        case .deleted(let id), .conflict(let id, _), .zoneMissing(let id), .missingOnServer(let id), .tooLarge(let id), .permissionDenied(let id): id
        case .failed(let id, _, _): id
        case .zoneSaved, .zoneDeleted, .zoneSaveFailed: nil
        }
    }
}

/// Changes fetched for one zone, delivered once its fetch completes.
struct SyncFetchedZone: Equatable, Sendable {
    let zone: SyncZone
    var changed: [SyncRecord]
    var deleted: [SyncRecordID]
    /// The shares of the zone's notes that changed, by their record's ID, or ended (`nil`); a whole fetch brings every
    /// one, and none ended.
    var shares: [SyncRecordID: SyncShareInfo?] = [:]
    /// Whether this came from a fetch from the start, so `changed` is every record the zone holds and `deleted` is empty:
    /// such a fetch reports no deletions, so whatever this Mac synced that's missing from it was deleted. A whole fetch
    /// delivers each zone that exists once, with all its records, from a snapshot no older than any save already
    /// reported, or what it leaves out is deleted here. One without the workspace's own record this Mac agreed was made
    /// again instead: this Mac forgets it, and merges with it by content at the next whole fetch (`WorkspaceSync.isMadeAgain`).
    var isWhole = false
}

enum SyncTransportError: Error {
    /// The build is signed without the container (an iOS build's `CKError.missingEntitlement`), so sync can't run in it.
    case unentitled
}

/// The iCloud side of sync: `CloudKitSyncTransport` in the app, an in-memory server in tests. A fetched record whose
/// type or fields this version can't read arrives as one from a newer version (`SyncRecord.schemaVersion`), never
/// dropped.
@MainActor
protocol SyncTransport: AnyObject {
    /// Told nothing once set to `nil`, which stopping does.
    var delegate: (any SyncTransportDelegate)? { get set }
    /// The signed-in account's stable identifier, or `nil` when no account is signed in; throws when it can't be read,
    /// `SyncTransportError.unentitled` when this build can never read it.
    func accountID() async throws -> String?
    /// Begins syncing `account`, as `accountID()` read it, from `state`, what `transport(didUpdateState:)` last reported,
    /// replacing whatever ran for a previous account, whose results are never reported after. It may read the server
    /// before it returns; a stop meanwhile leaves nothing running.
    func start(with state: Data?, account: String) async
    /// Ends whatever runs, its queue included, so nothing syncs for an account until `start` is called again.
    func stop()
    /// Queues `changes`, sending each zone's in the order queued, across batches too. Saving a record cancels a queued
    /// deletion of it, and the reverse.
    func enqueue(_ changes: [SyncPendingChange])
    /// Drops whatever is queued for `zone`, for a workspace gone before it was sent.
    func cancelPending(in zone: SyncZone)
    func fetchChanges() async
    func sendChanges() async
    /// Fetches over from the start, so the next fetch is whole, everything that exists and no deletion, or fails; what's
    /// queued to send stays queued.
    func resetState()
}

@MainActor
protocol SyncTransportDelegate: AnyObject {
    /// The record to send for `id` as this Mac holds it now, or `nil` when it no longer exists, which drops the change.
    func record(for id: SyncRecordID) -> SyncRecord?
    /// The server's tag (`SyncRecord.changeTag`) for the version of `id` this Mac last agreed on, so a fetch can skip
    /// downloading a version it already holds, as its own save.
    func agreedChangeTag(for id: SyncRecordID) -> String?
    /// The records of `zone` this Mac holds an agreed version of, so a fetch that lists all the zone holds, and no
    /// deletion, can tell which went.
    func syncedRecordIDs(in zone: SyncZone) -> Set<SyncRecordID>
    /// Whether `change` may go out now. The transport asks before sending each change, whoever started the send, keeps
    /// one refused queued, and offers it again once a fetch finishes.
    func shouldSend(_ change: SyncPendingChange) -> Bool
    func transport(didFetch zone: SyncFetchedZone)
    func transport(didDeleteZone zone: SyncZone, reason: SyncZoneDeletionReason)
    /// A fetch finished: every zone it touched has been delivered. `wasWhole` when it fetched from the start, as after
    /// `resetState`, or as the server can require, so its zones are complete and any other zone synced before is gone.
    func transportDidFinishFetching(wasWhole: Bool)
    func transport(didSend results: [SyncSendResult])
    /// A fetch failed, as when the network dropped. With `lostChanges`, changes it fetched were dropped undelivered,
    /// which the next incremental fetch won't bring again, so everything must be fetched again.
    /// `offline` when it failed for the network: a refetch only the network cut short waits for a fetch that reaches
    /// iCloud, rather than for Sync Now as one that fell short does, and so does Notes' Welcome (`WorkspaceSync.lastCutOff`).
    func transportFetchFailed(_ message: String, lostChanges: Bool, offline: Bool)
    /// The transport's state changed; persist it once what it covers is applied. Reported only between fetches, never
    /// while a zone it covers is still being delivered.
    func transport(didUpdateState state: Data)
    func transportAccountDidChange()
    /// The transport would fetch now, as when the server is reachable again after it failed to: sync soon.
    func transportWantsSync()
    /// The engine began a fetch of its own, as on a push or once the network is back.
    func transportWillFetchOnItsOwn()
    /// The transport began or ended reaching iCloud, whoever asked.
    func transport(isActive: Bool)
}

extension SyncTransportDelegate {
    func transportFetchFailed(_ message: String, lostChanges: Bool) {
        transportFetchFailed(message, lostChanges: lostChanges, offline: false)
    }
}
