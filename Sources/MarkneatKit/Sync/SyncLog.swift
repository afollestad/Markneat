import Foundation
import os

/// Sync's trail in the unified log, for watching it against iCloud (`DEVELOPMENT.md`, iCloud): the bundle ID's
/// subsystem, category `sync`. Every message is fixed text with counts, kinds, and CloudKit error codes, all public, and
/// never a record, payload, name, or path, which would copy people's notes into the system log.
enum SyncLog {
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.afollestad.markneat", category: "sync")
}

extension SyncZone {
    /// The zone's kind, which a log may show; its name holds a workspace's ID.
    var logKind: String {
        switch self {
        case .library: "library"
        case .workspace: "workspace"
        case .shared: "shared"
        }
    }
}

extension SyncFetchedZone {
    /// What arrived, in counts: "workspace zone: 3 changed, 1 deleted (whole)".
    var logSummary: String {
        "\(zone.logKind) zone: \(changed.count) changed, \(deleted.count) deleted\(isWhole ? " (whole)" : "")"
    }
}

extension SyncSendResult {
    /// The result's kind, without the record it's about.
    var logKind: String {
        switch self {
        case .saved: "saved"
        case .deleted: "deleted"
        case .zoneSaved: "zone saved"
        case .zoneSaveFailed: "zone save failed"
        case .zoneDeleted: "zone deleted"
        case .conflict: "conflict"
        case .zoneMissing: "zone missing"
        case .missingOnServer: "missing on server"
        case .tooLarge: "too large"
        case .permissionDenied: "permission denied"
        case .failed: "failed"
        }
    }

    /// How many of each kind `results` holds, in the order each first appears: "2 saved, 1 conflict".
    static func logSummary(_ results: [SyncSendResult]) -> String {
        var kinds: [String] = []
        var counts: [String: Int] = [:]
        for result in results {
            if counts[result.logKind] == nil {
                kinds.append(result.logKind)
            }
            counts[result.logKind, default: 0] += 1
        }
        let parts = kinds.map { "\(counts[$0] ?? 0) \($0)" }
        return parts.isEmpty ? "nothing" : parts.joined(separator: ", ")
    }
}

extension SyncZoneDeletionReason {
    var logKind: String {
        switch self {
        case .deleted: "deleted"
        case .purged: "purged"
        case .encryptedDataReset: "encrypted data reset"
        }
    }
}

extension SyncStatus {
    /// The status's kind, without the time or message it carries.
    var logKind: String {
        switch self {
        case .unavailable: "unavailable"
        case .off: "off"
        case .signedOut: "signed out"
        case .syncing: "syncing"
        case .upToDate: "up to date"
        case .accountChanged: "account changed"
        case .stopped: "stopped"
        case .failed: "failed"
        }
    }
}
