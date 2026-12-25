import CloudKit
import Foundation

/// What goes out: each batch built as the engine asks, under the server's per-request limits and only as sync allows, and
/// what the engine reports sent, handed to sync, or held while a whole fetch runs.
extension CloudKitSyncTransport {
    func sendChanges() async {
        guard let engine else {
            return
        }
        let generation = generation
        releaseZoneChanges()
        do {
            try await Self.detached { try await engine.sendChanges() }
        } catch {
            guard generation == self.generation else {
                return
            }
            if let failure = CloudKitSendResults.sendFailure(error, scope: scope) {
                SyncLog.logger.error("Sending failed (error \(CloudKitRecords.code(of: error), privacy: .public))")
                delegate?.transport(didSend: [failure])
            } else {
                SyncLog.logger.info("Sending ended with changes refused, each as the engine reported it")
            }
        }
    }

    /// The engine's next batch: what `shouldSend` allows of what's pending, in the order queued, up to the server's
    /// per-request limits, which the engine leaves to whoever builds the batch. A change to a record Markneat never writes
    /// (`CloudKitRecords.syncID`) is dropped.
    func nextBatch(
        _ context: CKSyncEngine.SendChangesContext,
        engine: CKSyncEngine,
        from generation: Int
    ) -> CKSyncEngine.RecordZoneChangeBatch? {
        guard generation == self.generation, let delegate else {
            return nil
        }
        // Nothing goes out while a whole fetch runs, while the server check reads, or from an engine being replaced, whose
        // picture of the server lacks what it fetched since; sync sends what waited after.
        let isRetiring = retiringGeneration == generation
        guard !isFetchingWhole, !isCheckingServer, !isRetiring else {
            let reason = isRetiring ? "from an engine being replaced" : isCheckingServer ? "during a server check" : "during a whole fetch"
            SyncLog.logger.info("Held a batch back \(reason, privacy: .public)")
            refusedChanges = true
            return nil
        }
        var saves: [CKRecord] = []
        var deletions: [CKRecord.ID] = []
        var bytes = 0
        var foreign: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in engine.state.pendingRecordZoneChanges where context.options.scope.contains(change) {
            guard let id = CloudKitRecords.syncID(change.recordID, scope: scope) else {
                foreign.append(change)
                continue
            }
            // A zone found made again sends nothing until a whole fetch settles its old records against the new.
            guard delegate.shouldSend(change.isDeletion ? .delete(id) : .save(id)), !saved.heldZones.contains(id.zone) else {
                refusedChanges = true
                continue
            }
            // Deletions are tiny; a save counts its encrypted fields. The first change always goes, however large.
            let record = change.isDeletion ? nil : self.record(for: change.recordID)
            let size = record.map(CloudKitRecords.batchCost) ?? CloudKitRecords.deletionSize
            let isFull = saves.count + deletions.count >= CloudKitRecords.batchItemLimit || bytes + size > batchBytes
            if isFull, !saves.isEmpty || !deletions.isEmpty {
                break
            }
            if let record {
                saves.append(record)
            } else if change.isDeletion {
                deletions.append(change.recordID)
            } else {
                continue
            }
            bytes += size
        }
        engine.state.remove(pendingRecordZoneChanges: foreign)
        guard !saves.isEmpty || !deletions.isEmpty else {
            return nil
        }
        sendsBegun += 1
        SyncLog.logger.info("""
            Sending a batch: \(saves.count, privacy: .public) saves, \(deletions.count, privacy: .public) deletions, \
            \(bytes / 1024, privacy: .public) of \(self.batchBytes / 1024, privacy: .public) KB
            """)
        return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: saves, recordIDsToDelete: deletions, atomicByZone: false)
    }

    /// The record to save for `recordID`, built now; one this Mac no longer has drops its change.
    private func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard let delegate, let id = CloudKitRecords.syncID(recordID, scope: scope) else {
            return nil
        }
        guard let record = delegate.record(for: id) else {
            engine?.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            handedOver.removeAll { $0 == .saveRecord(recordID) }
            return nil
        }
        return CloudKitRecords.ckRecord(record)
    }

    /// Reports what was sent; a batch refused as too large for the request, not for any one record, makes the next
    /// smaller. `results` are its results, converted and staged as the event was first handled (`CloudKitConvertedEvent`).
    func sentRecordZoneChanges(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, results: [SyncSendResult]) {
        let reported = Set(sent.savedRecords.map(\.recordID) + sent.failedRecordSaves.map(\.record.recordID)
            + sent.deletedRecordIDs + Array(sent.failedRecordDeletes.keys))
        handedOver.removeAll { reported.contains($0.recordID) }
        let alone = CloudKitSendResults.isAlone(sent)
        // Saves refused only because their batch overflowed go again, in smaller batches, unreported: the engine drops them.
        let overflowed = alone ? [] : sent.failedRecordSaves.filter { failure in
            failure.error.code == .limitExceeded && CloudKitRecords.estimatedSize(failure.record) <= CloudKitRecords.recordByteLimit
        }.map(\.record.recordID)
        if !overflowed.isEmpty, let engine {
            batchBytes = max(batchBytes / 2, CloudKitRecords.recordByteLimit / 4)
            SyncLog.logger.notice("A batch was too large; the next carries at most \(self.batchBytes / 1024, privacy: .public) KB")
            let requeued = overflowed.map { CKSyncEngine.PendingRecordZoneChange.saveRecord($0) }
            engine.state.add(pendingRecordZoneChanges: requeued)
            handedOver += requeued
        }
        let resent = Set(overflowed.compactMap { CloudKitRecords.syncID($0, scope: scope) })
        reportSent(results.filter { result in
            guard case .failed(let id?, _, _) = result else {
                return true
            }
            return !resent.contains(id)
        })
    }

    /// Hands send results to sync, or holds them while a whole fetch runs (`heldResults`).
    func reportSent(_ results: [SyncSendResult]) {
        if isFetchingWhole {
            heldResults.append(results)
        } else {
            delegate?.transport(didSend: results)
        }
    }

    /// Hands over what was held while a whole fetch ran, now that it ended.
    func releaseHeldResults() {
        let held = heldResults
        heldResults = []
        for results in held {
            delegate?.transport(didSend: results)
        }
    }
}
