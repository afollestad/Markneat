import CloudKit
import Foundation

/// What the engine reports, as `SyncLog` records it: counts, kinds, and error codes only.
extension CloudKitSyncTransport {
    func log(_ event: CKSyncEngine.Event) {
        switch event {
        case .accountChange(let change):
            SyncLog.logger.notice("The engine reported an account \(change.changeType.logKind, privacy: .public)")
        case .fetchedDatabaseChanges(let changes):
            SyncLog.logger.info("""
                Fetched database changes: \(changes.modifications.count, privacy: .public) zones changed, \
                \(changes.deletions.count, privacy: .public) deleted
                """)
        case .willFetchChanges(let will):
            SyncLog.logger.info("Fetch began (\(will.context.reason == .manual ? "asked" : "the engine's own", privacy: .public))")
        case .didFetchRecordZoneChanges(let zone):
            if let error = zone.error {
                SyncLog.logger.error("A zone's fetch failed (error \(error.code.rawValue, privacy: .public))")
            }
        case .sentRecordZoneChanges(let sent):
            let codes = Set(sent.failedRecordSaves.map(\.error.code.rawValue) + sent.failedRecordDeletes.values.map(\.code.rawValue))
            if !codes.isEmpty {
                SyncLog.logger.notice("Changes refused (errors \(codes.sorted().map(String.init).joined(separator: ", "), privacy: .public))")
            }
        case .stateUpdate, .sentDatabaseChanges, .fetchedRecordZoneChanges, .willFetchRecordZoneChanges, .didFetchChanges,
             .willSendChanges, .didSendChanges:
            break
        @unknown default:
            break
        }
    }
}

extension CKAccountStatus {
    var logKind: String {
        switch self {
        case .available: "available"
        case .noAccount: "no account"
        case .restricted: "restricted"
        case .temporarilyUnavailable: "temporarily unavailable"
        case .couldNotDetermine: "couldn't be determined"
        @unknown default: "unknown"
        }
    }
}

extension CKSyncEngine.Event.AccountChange.ChangeType {
    var logKind: String {
        switch self {
        case .signIn: "sign-in"
        case .signOut: "sign-out"
        case .switchAccounts: "switch"
        @unknown default: "unknown"
        }
    }
}
