import Foundation

/// The account's notes password (`NotesLockStore`), one record in the library zone. It syncs while sync runs at all, not
/// with either toggle: without it, a device couldn't open the locked notes it holds.
extension WorkspaceSync {
    func notesLockChanged() {
        reconcileNotesLock()
        scheduleLocalSync()
    }

    func reconcileNotesLock() {
        guard let store, let notesLock, !store.state.notesLockDeferred else {
            return
        }
        guard let lock = notesLock.lock else {
            // Its file was lost since it was agreed: a password set now would go over the account's, keys and all.
            if store.base(.notesLock) != nil {
                store.removeBase(.notesLock)
                requestRefetch()
            }
            return
        }
        let digest = SyncDigest.of(SyncPayloads.encode(lock))
        guard store.base(.notesLock)?.digest != digest else {
            store.clearPending(.notesLock)
            return
        }
        store.notePending(.notesLock, fingerprint: digest, at: now())
        var changes: [SyncPendingChange] = []
        if !store.hasBases(in: .library) {
            changes.append(.saveZone(.library))
        }
        changes.append(.save(.notesLock))
        queueLocal(changes)
    }

    func notesLockRecord() -> (SyncRecord, SentRecord)? {
        guard let lock = notesLock?.lock else {
            return nil
        }
        let payload = SyncPayloads.encode(lock)
        return (SyncRecord(id: .notesLock, type: .notesLock, payload: payload), SentRecord(base: .init(digest: SyncDigest.of(payload))))
    }

    func applyNotesLock(_ record: SyncRecord) {
        guard let store, let notesLock else {
            return
        }
        guard record.schemaVersion <= SyncBaseStore.version else {
            store.update { state in
                state.notesLockDeferred = true
                state.deferredAt = SyncBaseStore.version
            }
            report("The notes password changed on a device with a newer Markneat; update Markneat here to sync it.")
            return
        }
        guard let remote = SyncPayloads.decode(NotesLock.self, from: record.payload) else {
            refetchAfterFailure()
            return
        }
        // The version agreed already, fetched again, never goes over a change made here since.
        if notesLock.lock == nil || store.base(record.id)?.changeTag != record.changeTag {
            do {
                try notesLock.take(remote)
            } catch {
                refetchAfterFailure()
                return
            }
        }
        store.setBase(record.id, SyncBaseStore.Base(digest: SyncDigest.of(SyncPayloads.encode(remote))).agreeing(with: record))
        reconcileNotesLock()
    }
}
