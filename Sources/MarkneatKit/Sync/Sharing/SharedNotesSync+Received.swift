import Foundation

/// A note another person shares with this account, and what they let it do.
public struct ReceivedNote: Hashable, Sendable {
    /// The owner's name as their Apple Account gives it, or else as their versions last did (`Records.names`); `nil` when
    /// neither does.
    public let ownerName: String?
    public let isReadOnly: Bool
    /// Whether this account may invite others to it.
    public let canInvite: Bool
    /// Whether a whole fetch missed it, so nothing of it is sent (`SharedNotesSync.isDetached`).
    public let isDetached: Bool
    /// Whether anyone with the link may join.
    public internal(set) var byLink = false
    /// Whether those who join through the link may edit.
    public internal(set) var linkCanEdit = false
    /// Everyone its share names, owner first; empty until a fetch brings the share.
    public internal(set) var members: [SharePerson] = []
    /// Its share's record, in the owner's zone.
    let share: SyncRecordID
}

extension WorkspaceSync {
    /// The note another person shares with this account at `path` in `workspace`, ignoring case as the volume does.
    public func receivedNote(at path: String, in workspace: WorkspaceID) -> ReceivedNote? {
        guard let notes = receivedNotes[workspace] else {
            return nil
        }
        return notes[path] ?? notes.first { $0.key.lowercased() == path.lowercased() }?.value
    }

    /// Whether another person shares the note at `path` in `workspace`, as last known until the account is read.
    public func isReceivedNote(at path: String, in workspace: WorkspaceID) -> Bool {
        receivedNote(at: path, in: workspace) != nil
            || lastReceivedPaths[workspace]?.contains { $0.lowercased() == path.lowercased() } == true
    }

    /// The latest edits of the shared note at `path` in `workspace`, either way shared, newest first.
    public func shareEdits(ofNoteAt path: String, in workspace: WorkspaceID) -> [ShareEdit] {
        let lowercased = path.lowercased()
        for notes in [sharedNoteEdits[workspace], receivedNoteEdits[workspace]].compactMap(\.self) {
            if let edits = notes[path] ?? notes.first(where: { $0.key.lowercased() == lowercased })?.value {
                return edits
            }
        }
        return []
    }
}

extension SharedNotesSync {
    /// Keeps what the shares `fetched` brought say; a whole one drops those it didn't bring. Their name for this
    /// account is what its shared records name as their editor (`outgoingRecord`).
    func keepShares(of fetched: SyncFetchedZone) {
        guard let store else {
            return
        }
        if let name = fetched.shares.values.lazy.compactMap({ $0?.userName }).first, sync.store?.state.userName != name {
            sync.store?.update { $0.userName = name }
        }
        if fetched.isWhole {
            for name in store.shares(in: fetched.zone).keys where fetched.shares[SyncRecordID(zone: fetched.zone, name: name)] == nil {
                store.setShare(SyncRecordID(zone: fetched.zone, name: name), nil)
            }
        }
        for (id, info) in fetched.shares {
            store.setShare(id, info.map { info in
                SyncBaseStore.Share(
                    participantCount: info.participantCount,
                    byLink: info.byLink,
                    title: info.title,
                    ownerName: info.ownerName,
                    isReadOnly: info.access.permission == .readOnly,
                    canInvite: info.access.canInvite,
                    linkCanEdit: info.linkCanEdit,
                    people: info.people
                )
            })
        }
    }

    /// Fills `WorkspaceSync.lastReceivedPaths` by what the last account's store kept; `open(account:)` goes on with that
    /// store, as loading a damaged one sets its file aside. Once until then: moves made meanwhile are only in the paths.
    func readReceivedPaths() {
        guard waitingStore == nil else {
            return
        }
        guard let folder = sync.lastAccountFolder(),
              FileManager.default.fileExists(atPath: directory.appendingPathComponent(folder, isDirectory: true).path) else {
            sync.lastReceivedPaths = [:]
            return
        }
        let store = SyncBaseStore(directory: directory, folder: folder)
        waitingStore = store
        // Keeps the mark that a damaged one's records are lost: the next load finds no file to tell by.
        store.save()
        var paths: [WorkspaceID: Set<String>] = [:]
        for placed in store.state.placed.values {
            if let workspace = placed.placement?.workspace, let root = placed.rootID, let entry = store.entry(root),
               entry.isMissing != true {
                paths[workspace, default: []].insert(entry.path)
            }
        }
        sync.lastReceivedPaths = paths
    }

    /// Mirrors the notes placed here, for `WorkspaceSync.receivedNotes`: only where they sync, as `sharedNote(at:)` finds them,
    /// which the private store says.
    func publishReceivedNotes() {
        var notes: [WorkspaceID: [String: ReceivedNote]] = [:]
        var edits: [WorkspaceID: [String: [ShareEdit]]] = [:]
        if let store {
            for root in placedRoots {
                guard let workspace = placed(root)?.workspace, sync.isSyncable(workspace),
                      let path = notePath(of: root), let name = store.base(root)?.shareName else {
                    continue
                }
                let share = store.shares(in: root.zone)[name]
                let names = store.names(in: root.zone)
                let people = SharePerson.listed((share?.people ?? []).map { $0.named(by: names) })
                let ownerName = share?.ownerName ?? root.zone.owner.flatMap { names[$0] }
                notes[workspace, default: [:]][path] = ReceivedNote(
                    ownerName: ownerName,
                    isReadOnly: share?.isReadOnly ?? false,
                    canInvite: share?.canInvite ?? false,
                    isDetached: isDetached(root),
                    byLink: share?.byLink ?? false,
                    linkCanEdit: share?.linkCanEdit ?? false,
                    members: people,
                    share: SyncRecordID(zone: root.zone, name: name)
                )
                edits[workspace, default: [:]][path] = ShareEdit.listed(
                    store.edits(of: root), people: people, owner: .other(name: ownerName, id: root.zone.owner),
                    userName: sync.store?.state.userName
                )
            }
        }
        if notes != sync.receivedNotes {
            sync.receivedNotes = notes
        }
        if edits != sync.receivedNoteEdits {
            sync.receivedNoteEdits = edits
        }
        sync.publishPins()
    }
}
