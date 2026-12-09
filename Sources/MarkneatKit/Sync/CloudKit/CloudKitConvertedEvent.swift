import CloudKit
import Foundation

/// An engine event with what its records carry converted, and their assets staged, as it's first handled
/// (`CloudKitSyncTransport.handle`), whether then or after waiting for a fetch's end (`waitingEvents`): the engine may
/// remove an event's asset files once `handleEvent` returns, so a large file fetched, or returned as a conflict's server
/// record, while it waited would otherwise arrive without its content.
struct CloudKitConvertedEvent {
    let event: CKSyncEngine.Event
    /// A fetch's changed records (`fetchedRecordZoneChanges`), empty for any other event.
    let fetched: [SyncRecord]
    /// A send's results (`sentRecordZoneChanges`), empty for any other event.
    let sent: [SyncSendResult]

    init(_ event: CKSyncEngine.Event, scope: CKDatabase.Scope, staging: URL) {
        self.event = event
        switch event {
        case .fetchedRecordZoneChanges(let changes):
            fetched = changes.modifications.compactMap { CloudKitRecords.syncRecord($0.record, scope: scope, staging: staging) }
            sent = []
        case .sentRecordZoneChanges(let sent):
            fetched = []
            self.sent = CloudKitSendResults.results(sent, alone: CloudKitSendResults.isAlone(sent), scope: scope, staging: staging)
        default:
            fetched = []
            sent = []
        }
    }

    /// Removes the copies staged for it, for one dropped unhandled.
    func discard() {
        CloudKitServerCheck.discard(fetched)
        CloudKitServerCheck.discard(sent.compactMap { result in
            if case .conflict(_, let server) = result { server } else { nil }
        })
    }
}
