import Foundation

/// A deletion made here that would stop sharing, waiting for the person (`WorkspaceSync.answer(_:)`).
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
                    guard let base = store.base(id), let share = base.shareName, waitsToStopSharing(id), !putBackNotes.contains(id) else {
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

    /// Lets the shared notes at or below `path` in `workspace`, about to go to the Trash here, stop their shares without
    /// asking again: the person was asked as they trashed them. Found by where they are now, which their bases name only
    /// once a move has gone out.
    public func letTrashStopSharing(at path: String, in workspace: WorkspaceID) -> StopSharingAnswer {
        let trashed = path.lowercased()
        let notes = (store?.entries(in: .workspace(workspace)) ?? [:]).filter { id, entry in
            Self.isAt(entry.path, orBelow: trashed) && store?.base(id)?.shareName != nil
        }
        return record(Set(notes.keys), at: trashed, in: workspace)
    }

    /// Gives `answer` again, for a Redo of its trash: for the notes it named, wherever a compare finds them now.
    public func letTrashStopSharing(again answer: StopSharingAnswer) -> StopSharingAnswer {
        record(answer.notes, at: answer.path, in: answer.workspace)
    }

    /// Takes `answer` up now its trash happened, rather than at the next compare, which a quit first would lose it to.
    public func trashed(answering answer: StopSharingAnswer) async {
        await reconcile(answer.workspace)
        store?.save()
    }

    /// Takes back `answer`, for a trash that didn't happen or was undone, so a later deletion there asks. A deletion it let
    /// go that hasn't gone, and that no other answer lets go, waits for the person again, which the note put back takes up
    /// as it was (`heldDeletions`).
    public func keepAskingToStopSharing(_ answer: StopSharingAnswer) {
        guard let taken = trashAnswers.removeValue(forKey: answer.id)?.taken else {
            return
        }
        // A compare listing the folder before the put-back would take it as still gone, with no answer to take.
        appliedGeneration[.workspace(answer.workspace), default: 0] += 1
        let named = trashAnswers.values.reduce(into: Set<SyncRecordID>()) { $0.formUnion($1.waiting.union($1.taken)) }
        let held = taken.subtracting(named).filter { store?.pending($0)?.stopsSharing == true }
        for id in held {
            store?.keepDeletionAsking(id)
            putBackNotes.insert(id)
        }
    }

    /// Queues the deletions `letTrashStopSharing` let go, for the notes gone since, as the person's answer. A note a
    /// compare still finds where it was trashed, as one that listed the folder before the trash, waits for the next; one
    /// moved out of it since wasn't trashed.
    func takeTrashStoppingSharing(in zone: SyncZone, at date: Date) {
        guard let store, case .workspace(let workspace) = zone else {
            return
        }
        putBackNotes = putBackNotes.filter { $0.zone != zone }
        for (key, answer) in trashAnswers where answer.workspace == workspace {
            // Sent, or dropped for another Mac's edit, which brought the note back.
            var taken = answer.taken.filter { store.pending($0)?.stopsSharing == true }
            let waiting = answer.waiting.filter { id in
                guard store.base(id) != nil else {
                    return false
                }
                guard let entry = store.entry(id) else {
                    store.notePending(id, fingerprint: nil, at: date)
                    store.letDeletionStopSharing(id)
                    taken.insert(id)
                    return false
                }
                return Self.isAt(entry.path, orBelow: answer.path)
            }
            trashAnswers[key] = waiting.isEmpty && taken.isEmpty ? nil : TrashAnswer(
                workspace: workspace, path: answer.path, waiting: waiting, taken: taken
            )
        }
    }

    private func record(_ notes: Set<SyncRecordID>, at path: String, in workspace: WorkspaceID) -> StopSharingAnswer {
        lastTrashAnswer += 1
        trashAnswers[lastTrashAnswer] = TrashAnswer(workspace: workspace, path: path, waiting: notes)
        return StopSharingAnswer(id: lastTrashAnswer, workspace: workspace, path: path, notes: notes)
    }

    private static func isAt(_ path: String, orBelow trashed: String) -> Bool {
        let path = path.lowercased()
        return path == trashed || path.hasPrefix(trashed + "/")
    }

    /// Lets the deletion asked about stop its shares, or, declined, brings back what it deleted here from iCloud, where
    /// those sharing it still have it.
    public func answer(_ question: StopSharingQuestion, stopSharing: Bool) async {
        await answer([(question, stopSharing)])
    }

    /// Answers several questions, then syncs once: each Cancel's alone would be a whole refetch.
    public func answer(_ answers: [(question: StopSharingQuestion, stopSharing: Bool)]) async {
        guard let store else {
            return
        }
        let settled = answers.filter { settle($0.question, stopSharing: $0.stopSharing, in: store) }
        guard !settled.isEmpty else {
            return
        }
        store.save()
        publishSharing()
        // The folders that held a note let go wait for a compare (`queueDifferences`).
        let workspaces = Set(settled.filter { $0.question.note != nil && $0.stopSharing }.map(\.question.workspace))
        for workspace in workspaces.sorted(by: { $0.rawValue < $1.rawValue }) {
            await reconcile(workspace)
        }
        await syncNow()
    }

    /// Applies one answer to the store; `false` when its question no longer stands.
    private func settle(_ question: StopSharingQuestion, stopSharing: Bool, in store: SyncBaseStore) -> Bool {
        if let note = question.note {
            guard waitsToStopSharing(note), store.base(note)?.shareName != nil else {
                return false
            }
            if stopSharing {
                store.letDeletionStopSharing(note)
            } else {
                bringBack(note, in: store)
            }
            return true
        }
        let workspace = question.workspace
        guard store.state.sharingDeletions[workspace] != nil else {
            return false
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
        return true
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

/// A trash's answer to whether the shared notes it held may stop sharing (`WorkspaceSync.letTrashStopSharing`), for an
/// Undo to take back and a Redo to give again.
public struct StopSharingAnswer: Sendable {
    let id: Int
    let workspace: WorkspaceID
    /// The path trashed, lowercased.
    let path: String
    let notes: Set<SyncRecordID>
}

/// What's left of a `StopSharingAnswer`.
struct TrashAnswer: Equatable {
    let workspace: WorkspaceID
    let path: String
    /// Those a compare is yet to find gone.
    var waiting: Set<SyncRecordID>
    /// Those whose deletions it let go, until they go or are dropped, for an Undo to take back.
    var taken: Set<SyncRecordID> = []
}
