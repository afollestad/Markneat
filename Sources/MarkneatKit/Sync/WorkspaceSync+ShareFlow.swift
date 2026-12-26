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

    /// Shares the note at `path` through `share`, which makes its share or finds the one it has
    /// (`CloudKitShareService.prepareShare`), refusing a note the server holds otherwise. Not yet shared, the note is
    /// compared and synced, then gets copies of the images its share can't hold as they are
    /// (`AssetAwareMover.copyForSharing`, with `unsavedNotes` and `rewrites`), which another sync sends. Refused twice, as
    /// for another Mac's change not here yet, it throws that.
    public func shareNote<Shared>(
        at path: String,
        in workspace: WorkspaceID,
        unsavedNotes: [URL],
        rewrites: RewriteExpectations?,
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared {
        let shared = try await sharing(at: path, in: workspace, unsavedNotes: unsavedNotes, rewrites: rewrites, through: share)
        if let root = registry.intactDirectory(for: workspace) {
            sharingCopies[WorkspacePaths.url(of: path, in: root)] = nil
        }
        return shared
    }

    private func sharing<Shared>(
        at path: String,
        in workspace: WorkspaceID,
        unsavedNotes: [URL],
        rewrites: RewriteExpectations?,
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared {
        if let shared = try await knownShare(at: path, in: workspace, through: share) {
            return shared
        }
        // Its own: the notes can lock while it syncs, as when the person goes to another app to send the link.
        let keys = rewrites?.keys.map { NoteKeyring($0.all) }
        // Compared and fetched first, a note just made or renamed is found, and another Mac's change to a link, sent
        // already, arrives before the rewrite rather than meeting it as a conflict.
        await reconcile(workspace)
        await syncAndWait()
        guard let found = shareableNote(at: path, in: workspace), let root = registry.intactDirectory(for: workspace) else {
            throw CloudKitShareError.notSynced
        }
        if found.share != nil, let shared = try await existingShare(of: found, through: share) {
            return shared
        }
        let url = WorkspacePaths.url(of: path, in: root)
        guard let leftOut = await linksToShare(of: found.root, in: root, keys: keys ?? self.keys) else {
            throw MarkdownFileStore.isLocked(url, to: keys ?? self.keys) ? MarkdownFileError.locked : CloudKitShareError.notSynced
        }
        let others = Set(filesInOtherShares(than: found).map { WorkspacePaths.url(of: $0, in: root) })
        let earlier = sharingCopies[url] ?? []
        let copies = try await Self.offMain {
            try AssetAwareMover.copyForSharing(
                url, in: root, otherShares: others, leavingOut: leftOut, unsavedNotes: unsavedNotes, madeEarlier: earlier,
                rewrites: rewrites, keys: keys
            )
        }
        if rewrites?.keys?.isEmpty == true {
            rewrites?.forgetLocked()
        }
        sharingCopies[url, default: []].formUnion(copies.files)
        var refused = false
        var sends = copies.count > 0
        while true {
            if sends {
                await reconcile(workspace)
                await syncAndWait()
                // Rewritten since it was read, and locked meanwhile, it would bring its media in only once it opens.
                _ = await readLinks(of: note(found.root).map { [$0] } ?? [], in: found.root.zone, root: root, keys: keys ?? self.keys)
            }
            sends = true
            guard let note = shareableNote(at: path, in: workspace) else {
                throw CloudKitShareError.notSynced
            }
            do {
                return try await shared(note, through: share)
            } catch CloudKitShareError.notSynced where !refused {
                refused = true
            }
        }
    }

    /// Notes the links of `id`, a note about to be shared, as this person's, but for what it returns
    /// (`leftOut`). `nil` when it can't be read, or changed meanwhile.
    func linksToShare(of id: SyncRecordID, in root: URL, keys: NoteKeyring?) async -> AssetAwareMover.LeftOut? {
        guard let note = note(id), await readLinks(of: [note], in: id.zone, root: root, keys: keys, sharingBegins: true),
              let media = sharedMedia[id], media.read == note else {
            return nil
        }
        store?.save()
        return leftOut(of: media, in: root)
    }

    /// `share`'s result for the note at `path`, shared as this Mac last fetched it, without syncing or copying; `nil`
    /// when it isn't, or its share ended since.
    func knownShare<Shared>(
        at path: String,
        in workspace: WorkspaceID,
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared? {
        guard let known = shareableNote(at: path, in: workspace), known.share != nil else {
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
                    guard let share = store.base(id)?.shareName, let entry = store.entry(id), !entry.isFolder else {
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
