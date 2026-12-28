import Foundation

/// Who a note of this person's own reaches through its share.
public struct ShareAudience: Hashable, Sendable {
    /// How many people besides the owner take part or are invited; 0 until a fetch brings its share.
    public let people: Int
    /// Whether anyone with the link may join.
    public let byLink: Bool
    /// Whether those who join through the link may edit.
    public internal(set) var linkCanEdit = false
    /// Everyone its share names, owner first: in `WorkspaceSync.sharedNotes` once a fetch brings the share.
    public internal(set) var members: [SharePerson] = []
}

/// Whether a note can be shared with people from here, and if not, why, in words.
public enum NoteSharingAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

/// Sharing a note with people from the share sheet: what it may offer, and the share it hands the system.
extension WorkspaceSync {
    /// Whether a note of `workspace` can be shared with people now; one not in iCloud yet is sent as it's shared.
    public func sharingAvailability(in workspace: WorkspaceID) -> NoteSharingAvailability {
        guard syncsWorkspaces else {
            return .unavailable("Turn on iCloud sync for workspaces in Settings to share notes with people.")
        }
        guard let store, isTransportStarted, canSync else {
            let reason = switch status {
            case .signedOut: "Sign in to iCloud to share notes with people."
            case .unavailable: SyncAvailability.unavailableReason
            default: "iCloud sync isn't ready yet."
            }
            return .unavailable(reason)
        }
        if store.state.deferred.contains(workspace) {
            return .unavailable("A newer Markneat syncs this workspace. Update Markneat to share its notes.")
        }
        guard isSyncable(workspace) else {
            return .unavailable("This workspace doesn't sync with iCloud now.")
        }
        guard !store.state.rejoining.contains(workspace) else {
            return .unavailable("This workspace is still catching up with iCloud. Try again once it syncs.")
        }
        return .available
    }

    /// Whether the note at `path` in `workspace` can be shared with people now: as any of the workspace's, but for one
    /// another person shares with this account, which only one they let invite may share on.
    public func sharingAvailability(ofNoteAt path: String, in workspace: WorkspaceID) -> NoteSharingAvailability {
        let availability = sharingAvailability(in: workspace)
        guard availability == .available, let received = receivedNote(at: path, in: workspace) else {
            return availability
        }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        if received.isDetached {
            return .unavailable("iCloud no longer lists “\(name)” as shared with you, so it can't be shared on.")
        }
        guard received.canInvite else {
            return .unavailable("Only \(received.ownerName ?? "the person who shared it with you") can invite people to “\(name)”.")
        }
        return .available
    }

    /// The note at `path` in `workspace`, compared first when no record has it yet. Sharing goes by it, not by its path:
    /// another Mac's note can take that before the person picks whom to share with, or as the note syncs. Its links are
    /// followed now for the same reason (`SharedLinks.Sharing.begins`).
    func noteToShare(at path: String, in workspace: WorkspaceID) async -> SharedMedia.Note? {
        if seenNote(at: path, in: workspace) == nil {
            await reconcile(workspace)
        }
        guard let note = seenNote(at: path, in: workspace) else {
            return nil
        }
        if let store, store.base(note.id)?.shareName == nil, let root = registry.intactDirectory(for: workspace) {
            store.offerLinks(of: note.id)
            _ = await linksToShare(of: note.id, in: root, keys: keys, sharing: .begins)
        }
        return note
    }

    /// Shares `note` (`noteToShare`) through `share`, which makes its share or finds the one it has
    /// (`CloudKitShareService.prepareShare`), refusing a note the server holds otherwise. Not yet shared, the note is
    /// compared and synced, then gets copies of the images its share can't hold as they are
    /// (`AssetAwareMover.copyForSharing`, with `unsavedNotes` and `rewrites`), which another sync sends; `leftOut` hears of
    /// those the share goes without, once it's made. Refused twice, as for another Mac's change not here yet, it throws that.
    func shareNote<Shared>(
        _ note: SharedMedia.Note,
        unsavedNotes: [URL],
        rewrites: RewriteExpectations?,
        leftOut: @MainActor ([String]) -> Void = { _ in },
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared {
        let shared = try await sharing(note, unsavedNotes: unsavedNotes, rewrites: rewrites, through: share)
        let names = takeLeftOut(of: note.id)
        if !names.isEmpty {
            leftOut(names)
        }
        return shared
    }

    /// The files that `id`'s share goes without, once it has one: the attempt that made it may have failed after.
    func takeLeftOut(of id: SyncRecordID) -> [String] {
        sharingAttempts.removeValue(forKey: id)?.leftOut ?? []
    }

    private func sharing<Shared>(
        _ begun: SharedMedia.Note,
        unsavedNotes: [URL],
        rewrites: RewriteExpectations?,
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared {
        if let shared = try await knownShare(begun.id, through: share) {
            return shared
        }
        // Its own: the notes can lock while it syncs, as when the person goes to another app to send the link.
        let keys = rewrites?.keys.map { NoteKeyring($0.all) }
        guard let workspace = begun.id.zone.workspace, let found = await synced(begun, keys: keys),
              let path = note(found.root)?.path, let root = registry.intactDirectory(for: workspace) else {
            throw CloudKitShareError.notSynced
        }
        if found.share != nil, let shared = try await existingShare(of: found, through: share) {
            return shared
        }
        guard store?.newer(found.root) == nil else {
            throw CloudKitShareError.newerVersion
        }
        let url = WorkspacePaths.url(of: path, in: root)
        guard let leftOut = await linksToShare(of: found.root, in: root, keys: keys ?? self.keys, sharing: .synced) else {
            throw MarkdownFileStore.isLocked(url, to: keys ?? self.keys) ? MarkdownFileError.locked : CloudKitShareError.notSynced
        }
        let others = Set(filesOutOfReach(of: found).map { WorkspacePaths.url(of: $0, in: root) })
        let earlier = sharingAttempts[begun.id]?.copies ?? []
        let reserved = linkedNames(around: url, besides: url)
        let copies = try await Self.offMain {
            try AssetAwareMover.copyForSharing(
                url, in: root, otherShares: others, leavingOut: leftOut, unsavedNotes: unsavedNotes, madeEarlier: earlier,
                reserved: reserved, rewrites: rewrites, keys: keys
            )
        }
        if rewrites?.keys?.isEmpty == true {
            rewrites?.forgetLocked()
        }
        sharingAttempts[begun.id] = (earlier.union(copies.files), copies.leftOut)
        var refused = false
        var sends = copies.count > 0
        while true {
            if sends {
                await reconcile(workspace)
                await syncAndWait()
            }
            sends = true
            guard await releaseUnshown(by: found.root, in: root, keys: keys ?? self.keys), let note = shareableNote(found.root) else {
                throw CloudKitShareError.notSynced
            }
            do {
                return try await shared(note, through: share)
            } catch CloudKitShareError.notSynced where !refused {
                refused = true
            }
        }
    }

    /// `begun`, compared and fetched first: a note just made or renamed is found, and another Mac's change to a link, sent
    /// already, arrives before the rewrite rather than meeting it as a conflict. Under its record, or, once another Mac's
    /// record of the same new note took its file, under that.
    private func synced(_ begun: SharedMedia.Note, keys: NoteKeyring?) async -> ShareableNote? {
        guard let workspace = begun.id.zone.workspace else {
            return nil
        }
        await reconcile(workspace)
        let begun = note(begun.id) ?? begun
        if let root = registry.intactDirectory(for: workspace) {
            // Where its links lead before another Mac's files can take those places; from the start for one whose share ended.
            let hadShare = store?.base(begun.id)?.shareName != nil
            _ = await linksToShare(of: begun.id, in: root, keys: keys ?? self.keys, sharing: hadShare ? .begins : .synced)
        }
        await syncAndWait()
        guard note(begun.id) == nil else {
            return shareableNote(begun.id)
        }
        return shareableNote(at: begun.path, in: workspace).flatMap { $0.digest == begun.digest ? $0 : nil }
    }

    /// Has the files an earlier share of the note `id` held, and it no longer shows, name it as `parent` no more: a share
    /// holds whatever does. Whether iCloud has them so. Reads the note first: rewritten since it was read, and locked
    /// meanwhile, it would bring its media in only once it opens.
    private func releaseUnshown(by id: SyncRecordID, in root: URL, keys: NoteKeyring?, again: Bool = true) async -> Bool {
        guard let store, let workspace = id.zone.workspace, let note = note(id),
              await readLinks(of: [note], in: id.zone, root: root, keys: keys),
              let media = sharedMedia[id], media.read == note else {
            return false
        }
        let links = media.links
        let shown = Set(links.filter { $0.isShown && $0.isInReach }.compactMap(\.path).map(SharedMedia.key))
        let unshown = store.baseIDs(in: id.zone).filter { file in
            store.base(file)?.parent == id.name && store.entry(file).map { !shown.contains(SharedMedia.key($0.path)) } ?? true
        }
        guard !unshown.isEmpty else {
            return true
        }
        unshown.forEach { releasing[$0] = id.name }
        defer { unshown.forEach { releasing[$0] = nil } }
        await reconcile(workspace)
        await syncAndWait()
        guard unshown.allSatisfy({ store.base($0)?.parent != id.name }) else {
            return false
        }
        // Another device's version may have come with that, showing less.
        return again && self.note(id) != note ? await releaseUnshown(by: id, in: root, keys: keys, again: false) : true
    }

    /// Notes the links of `id`, a note about to be shared, as this person's, but for what it returns
    /// (`leftOut`). `nil` when it can't be read, or changed meanwhile.
    func linksToShare(
        of id: SyncRecordID, in root: URL, keys: NoteKeyring?, sharing: SharedLinks.Sharing
    ) async -> AssetAwareMover.LeftOut? {
        guard let note = note(id), await readLinks(of: [note], in: id.zone, root: root, keys: keys, sharing: sharing),
              let media = sharedMedia[id], media.read == note else {
            return nil
        }
        store?.save()
        return leftOut(of: media, in: root)
    }

    /// `share`'s result for the note `id`, shared as this Mac last fetched it, without syncing or copying; `nil`
    /// when it isn't, or its share ended since.
    func knownShare<Shared>(_ id: SyncRecordID, through share: (ShareableNote) async throws -> Shared) async throws -> Shared? {
        guard let known = shareableNote(id), known.share != nil else {
            return nil
        }
        return try await existingShare(of: known, through: share)
    }

    /// `share`'s result for `note`, which had a share as this Mac last fetched it; `nil` when refused as not synced, so
    /// it's shared anew.
    private func existingShare<Shared>(of note: ShareableNote, through share: (ShareableNote) async throws -> Shared) async throws -> Shared? {
        do {
            return try await shared(note, through: share)
        } catch CloudKitShareError.notSynced {
            return nil
        }
    }

    /// `share`'s result for `note`, after which a sync fetches the note as its share stamped it.
    private func shared<Shared>(_ note: ShareableNote, through share: (ShareableNote) async throws -> Shared) async throws -> Shared {
        if note.share == nil {
            // First, as a fetch can bring the share, and what others did to the note in it, before this hears it was made.
            store?.noteSharing(note.root, as: note.newShare)
        }
        let shared = try await share(note)
        // Not awaited: the share sheet waits on this, and goes on once it has the share.
        Task { await syncNow() }
        return shared
    }

    @concurrent
    private static func offMain<Value: Sendable>(_ work: @Sendable () throws -> Value) async throws -> Value {
        try work()
    }

    /// Carries the shared and pinned notes at or below `old` to `new` for a move Markneat made, before sync hears it
    /// (`itemMoved`).
    public func sharedItemMoved(from old: String, to new: String, in workspace: WorkspaceID) {
        // A window reports sync's own move of its file too, once the file that took the name may be there (`moveAside`).
        if let root = registry.directory(for: workspace),
           FileNames.isTaken(root.appendingPathComponent(old), excluding: root.appendingPathComponent(new)) {
            return
        }
        pinsMoved(from: old, to: new, in: workspace)
        let notes = sharedNotes[workspace].map { Self.moving($0, from: old, to: new) }
        if notes != sharedNotes[workspace] {
            sharedNotes[workspace] = notes
        }
        let edits = sharedNoteEdits[workspace].map { Self.moving($0, from: old, to: new) }
        if edits != sharedNoteEdits[workspace] {
            sharedNoteEdits[workspace] = edits
        }
        if let paths = lastReceivedPaths[workspace] {
            let named = Dictionary(uniqueKeysWithValues: paths.map { ($0, ()) })
            lastReceivedPaths[workspace] = Set(Self.moving(named, from: old, to: new).keys)
        }
    }

    private static func moving<Value>(_ notes: [String: Value], from old: String, to new: String) -> [String: Value] {
        var moved = notes
        for (path, value) in notes where path == old || path.hasPrefix(old + "/") {
            moved[path] = nil
            moved[new + path.dropFirst(old.count)] = value
        }
        return moved
    }

    /// Mirrors which notes this person shares, by workspace and path, for the sidebar: `zone`'s alone when given.
    func publishSharedNotes(in zone: SyncZone? = nil) {
        var notes = zone == nil ? [:] : sharedNotes
        var edits = zone == nil ? [:] : sharedNoteEdits
        if let zone, case .workspace(let workspace) = zone {
            notes[workspace] = nil
            edits[workspace] = nil
        }
        if let store {
            for zone in zone.map({ [$0] }) ?? Array(store.syncedZones) {
                guard case .workspace(let workspace) = zone else {
                    continue
                }
                let shares = store.shares(in: zone)
                for id in store.baseIDs(in: zone) {
                    guard let share = store.liveShare(of: id), let entry = store.entry(id), !entry.isFolder else {
                        continue
                    }
                    let known = shares[share]
                    let names = store.names(in: zone)
                    let people = SharePerson.listed((known?.people ?? []).map { $0.named(by: names) })
                    notes[workspace, default: [:]][entry.path] = ShareAudience(
                        people: known?.participantCount ?? 0, byLink: known?.byLink ?? false, linkCanEdit: known?.linkCanEdit ?? false,
                        members: people
                    )
                    edits[workspace, default: [:]][entry.path] = ShareEdit.listed(
                        store.edits(of: id), people: people, owner: .thisAccount, userName: sharingName
                    )
                }
            }
        }
        if notes != sharedNotes {
            sharedNotes = notes
        }
        if edits != sharedNoteEdits {
            sharedNoteEdits = edits
        }
    }
}
