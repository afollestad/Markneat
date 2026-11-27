import CloudKit
import Foundation

/// Hands the engine's calls to the transport on the main actor, tagged with the engine they came from.
final class CloudKitEngineDelegate: CKSyncEngineDelegate {
    let transport: CloudKitSyncTransport
    let generation: Int

    init(transport: CloudKitSyncTransport, generation: Int) {
        self.transport = transport
        self.generation = generation
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await transport.handle(event, from: generation)
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await transport.nextBatch(context, engine: syncEngine, from: generation)
    }
}

extension CloudKitSyncTransport {
    /// Awaits `call` into the engine from a detached task. A task begun inside one of the engine's callbacks, as many of
    /// sync's are (a fetch's end offering again what was refused, a sync a delivered change schedules), keeps that
    /// callback's task-local values, and the engine traps on an await it takes for a call back into its delegate ("BUG IN
    /// CLIENT OF CLOUDKIT").
    nonisolated static func detached<Value: Sendable>(_ call: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try await Task.detached(priority: Task.currentPriority) { try await call() }.value
    }
}

extension CKSyncEngine.Event {
    /// Whether this is part of a fetch, or the engine's state, rather than its account or what it sends.
    var isFetchOrState: Bool {
        switch self {
        case .stateUpdate, .willFetchChanges, .willFetchRecordZoneChanges, .fetchedDatabaseChanges, .fetchedRecordZoneChanges,
             .didFetchRecordZoneChanges, .didFetchChanges:
            true
        case .accountChange, .sentDatabaseChanges, .sentRecordZoneChanges, .willSendChanges, .didSendChanges:
            false
        @unknown default:
            false
        }
    }
}

extension CKSyncEngine.PendingRecordZoneChange {
    var recordID: CKRecord.ID {
        switch self {
        case .saveRecord(let id), .deleteRecord(let id): id
        @unknown default: CKRecord.ID(recordName: "")
        }
    }

    var isDeletion: Bool {
        if case .deleteRecord = self {
            return true
        }
        return false
    }
}

extension CKSyncEngine.PendingDatabaseChange {
    var zoneID: CKRecordZone.ID {
        switch self {
        case .saveZone(let zone): zone.zoneID
        case .deleteZone(let id): id
        @unknown default: CKRecordZone.ID()
        }
    }
}
