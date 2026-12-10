import Foundation

/// A deletion made here that would stop sharing, waiting for the person (`WorkspaceSync.answer(_:stopSharing:)`).
public struct StopSharingQuestion: Hashable, Sendable, Identifiable {
    public enum Subject: Hashable, Sendable {
        /// A shared note, by its path relative to its workspace's folder, and whom its share reaches.
        case note(path: String, audience: ShareAudience)
        /// A workspace, and how many of its notes are shared.
        case workspace(String, sharedNotes: Int)
    }

    public let id: String
    public let workspace: WorkspaceID
    public let subject: Subject
    let note: SyncRecordID?
}

/// Deletions made here that would end shares, held until the person answers: a shared note's, with the media of its share
/// and the folders holding them deleted with it (`queueDifferences`); and a workspace's holding shared notes, at its
/// tombstone, which its zone's deletion follows. A no brings back from iCloud what the deletion took here.
extension WorkspaceSync {
    /// Whether `id`'s deletion waits for the person: it's a shared note's, or a medium's in the share of one, whose
    /// deletion the person hasn't let stop its share.
    func waitsToStopSharing(_ id: SyncRecordID) -> Bool {
        guard let store, let base = store.base(id) else {
            return false
        }
        let note = base.shareName != nil ? id : base.parent.map { SyncRecordID(zone: id.zone, name: $0) }
        guard let note, store.base(note)?.shareName != nil, let pending = store.pending(note), pending.isDeletion else {
            return false
        }
        return pending.stopsSharing != true
    }

    /// The held shared notes and media deleted here, by lowercased path, which a file put back there, as from the
    /// Trash, syncs again as.
    func heldDeletions(in zone: SyncZone) -> [String: SyncRecordID] {
        guard let store else {
            return [:]
        }
        var held: [String: SyncRecordID] = [:]
        for id in store.pendingIDs(in: zone) where !id.name.hasPrefix(SyncRecordID.folderPrefix) && store.entry(id) == nil {
            if let path = store.base(id)?.path?.lowercased(), store.pending(id)?.isDeletion == true, waitsToStopSharing(id) {
                held[path] = min(held[path] ?? id, id)
            }
        }
        return held
    }

    /// Whether a deletion waits to be sent that the person isn't being asked about.
    var owesADeletion: Bool {
        guard let store, store.hasPendingDeletion else {
            return false
        }
        return store.syncedZones.contains { zone in
            store.pendingIDs(in: zone).contains { store.pending($0)?.isDeletion == true && !waitsToStopSharing($0) }
        }
    }

    /// Holds the tombstone of a workspace deleted here while its notes are shared; `forget`ting its zone loses which.
    func holdIfSharing(_ id: WorkspaceID, in store: SyncBaseStore) {
        let zone = SyncZone.workspace(id)
        let shared = store.baseIDs(in: zone).filter { store.base($0)?.shareName != nil }.count
        guard shared > 0 else {
            return
        }
        let name = store.entry(.workspace(id))?.path ?? store.base(.workspace(id))?.path ?? ""
        store.update { $0.sharingDeletions[id] = SyncBaseStore.SharingDeletion(name: name, sharedNotes: shared) }
    }

    /// Mirrors what sharing shows: the questions waiting, and the notes shared, in `zone` alone when given.
    func publishSharing(in zone: SyncZone? = nil) {
        publishStopSharingQuestions()
        publishSharedNotes(in: zone)
    }

    private func publishStopSharingQuestions() {
        var questions: [StopSharingQuestion] = []
        if let store {
            for zone in store.syncedZones.sorted(by: { $0.storageKey < $1.storageKey }) {
                // One held back or asked about here takes no answer (`mayGoOut`).
                guard case .workspace(let workspace) = zone, isSyncable(workspace) else {
                    continue
                }
                let shares = store.shares(in: zone)
                for id in store.pendingIDs(in: zone).sorted() {
                    guard let base = store.base(id), let share = base.shareName, waitsToStopSharing(id) else {
                        continue
                    }
                    let audience = ShareAudience(people: shares[share]?.participantCount ?? 0, byLink: shares[share]?.byLink ?? false)
                    let subject = StopSharingQuestion.Subject.note(path: base.path ?? "", audience: audience)
                    questions.append(StopSharingQuestion(id: id.description, workspace: workspace, subject: subject, note: id))
                }
            }
            for (workspace, deletion) in store.state.sharingDeletions.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let subject = StopSharingQuestion.Subject.workspace(deletion.name, sharedNotes: deletion.sharedNotes)
                questions.append(StopSharingQuestion(id: "workspace/" + workspace.rawValue, workspace: workspace, subject: subject, note: nil))
            }
        }
        if questions != stopSharingQuestions {
            stopSharingQuestions = questions
        }
    }

    /// Lets the deletion asked about stop its shares, or, declined, brings back what it deleted here from iCloud, where
    /// those sharing it still have it.
    public func answer(_ question: StopSharingQuestion, stopSharing: Bool) async {
        guard let store else {
            return
        }
        if let note = question.note {
            guard waitsToStopSharing(note), store.base(note)?.shareName != nil else {
                return
            }
            if stopSharing {
                store.letDeletionStopSharing(note)
            } else {
                bringBack(note, in: store)
            }
        } else {
            let workspace = question.workspace
            guard store.state.sharingDeletions[workspace] != nil else {
                return
            }
            store.update { state in
                state.sharingDeletions[workspace] = nil
                if !stopSharing {
                    // Its zone, forgotten here, comes whole with the refetch, as a workspace another Mac made.
                    state.outgoingTombstones.remove(workspace)
                }
            }
            if !stopSharing {
                requestRefetch()
            }
        }
        store.save()
        publishSharing()
        if question.note != nil, stopSharing {
            // The folders that held it wait for a compare (`queueDifferences`).
            await reconcile(question.workspace)
        }
        await syncNow()
    }

    /// Forgets a shared note deleted here, and the media of its share and the folders holding them deleted with it, so
    /// the refetch brings them back as new. Their bases go too: kept, the next compare would find them deleted again.
    private func bringBack(_ note: SyncRecordID, in store: SyncBaseStore) {
        let media = store.pendingIDs(in: note.zone).filter { id in
            store.pending(id)?.isDeletion == true && store.base(id)?.parent == note.name
        }
        let paths = ([note] + media).compactMap { store.base($0)?.path?.lowercased() }
        let folders = store.baseIDs(in: note.zone).filter { id in
            guard id.name.hasPrefix(SyncRecordID.folderPrefix), store.entry(id) == nil, let folder = store.base(id)?.path?.lowercased() else {
                return false
            }
            return paths.contains { $0.hasPrefix(folder + "/") }
        }
        for id in [note] + media + folders {
            store.clearPending(id)
            store.removeBase(id)
            sharedMedia[id] = nil
            shareParents[id.zone]?[id.name] = nil
        }
        requestRefetch()
    }
}
