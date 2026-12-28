import Foundation

/// The files a workspace's folder holds for another sync, a shared note placed here and its media, which this one never
/// sends. It claims a file before writing it, and lets it go only once it's in the Trash; after each claim, write, move,
/// or release, and once claims are known again, it calls `claimsChanged`, so no listing of the folder made meanwhile
/// takes a file for this Mac's own or moves a claim back.
@MainActor
protocol SyncClaimSource: AnyObject {
    /// `workspace`'s claimed files as last recorded, by the record each holds, with each written file's identifier; `nil`
    /// only while claims it made can't be known, as once its store was lost, until it has fetched whole. Meanwhile no
    /// compare records anything new, and another Mac's file waits that would land on one never synced.
    func claims(in workspace: WorkspaceID) -> [SyncRecordID: SyncBaseStore.Entry]?
    /// The note whose share holds `id`.
    func root(of id: SyncRecordID) -> SyncRecordID?
    /// Where claimed files are now, as a compare found them or an item's move carried them; `nil` for one a compare
    /// didn't find: not written yet, or gone from the workspace, which it lets go or writes again before the next compare,
    /// or a file made at its path is taken for it. Called from within sync: it changes no file and calls nothing of sync's.
    /// `movedHere` when the person moved them on this Mac, not this sync following another Mac's move.
    func claimsFound(_ found: [SyncRecordID: SyncBaseStore.Entry?], in workspace: WorkspaceID, movedHere: Bool)
}

/// Keeps claimed files out of this sync: a compare leaves them out (`unclaimed`), following each where it went, and a
/// file another Mac sends to a claimed path goes beside it (`placeNew`). A file this sync holds never becomes claimed,
/// even moved onto a claimed path: it would go out in the share.
extension WorkspaceSync {
    /// What's claimed in `workspace` changed: a listing of its folder made meanwhile is stale (`reconcile`).
    func claimsChanged(in workspace: WorkspaceID) {
        appliedGeneration[.workspace(workspace), default: 0] += 1
        dirtyWorkspaces.insert(workspace)
        scheduleLocalSync()
    }

    /// Whether this sync holds an item at `path` in `workspace`, as the disk spells it (`SyncFileWriter.onDisk`) but for case.
    func holdsItem(at path: String, in workspace: WorkspaceID) -> Bool {
        let path = path.lowercased()
        return store?.entries(in: .workspace(workspace)).values.contains { $0.path.lowercased() == path } ?? false
    }

    /// Whether another file is at the place of `entry`, a shared file of `workspace`'s: its text would go to the people that's
    /// shared with (`SyncBaseStore.Entry.isReplaced`). A copy of it was created when it was too, but another record holds that.
    func isReplaced(_ entry: SyncBaseStore.Entry, of id: SyncRecordID, in workspace: WorkspaceID) -> Bool {
        guard let root = registry.intactDirectory(for: workspace), !entry.isFolder,
              let item = WorkspaceScanner.item(at: root.appendingPathComponent(entry.path), path: entry.path) else {
            return false
        }
        guard !entry.isReplaced(by: item) else {
            return true
        }
        guard let fileID = item.fileID, fileID != entry.fileID, let store else {
            return false
        }
        // Its own, renamed, with a copy no compare has seen at its place, or in the Trash, with a file made there since.
        if let own = entry.fileID, let kept = WorkspaceScanner.file(own, onVolumeOf: root), !SyncItemMatcher.isBackup(kept.path, of: entry.path),
           item.created != entry.created || WorkspaceScanner.path(ofFile: own, in: root) != nil {
            return true
        }
        let path = entry.path.lowercased()
        let claims = claims(in: .workspace(workspace)) ?? [:]
        return store.entries(in: .workspace(workspace)).merging(claims) { own, _ in own }.contains { other, held in
            other != id && (held.fileID == fileID || held.isMissing != true && held.path.lowercased() == path
                || mayBeSaved(item, from: held, isAgreed: claims[other] != nil || store.base(other) != nil, in: root))
        }
    }

    /// Whether `item`, at another entry's place, may be the file of `held` saved since and moved there (`SyncItemMatcher`).
    private func mayBeSaved(_ item: ScannedItem, from held: SyncBaseStore.Entry, isAgreed: Bool, in root: URL) -> Bool {
        guard !held.isFolder, let created = held.created, created == item.created,
              isAgreed || !SyncItemMatcher.isBackup(held.path, of: item.path),
              WorkspaceScanner.item(at: root.appendingPathComponent(held.path), path: held.path)?.created != created else {
            return false
        }
        return held.fileID.flatMap { WorkspaceScanner.file($0, onVolumeOf: root) } == nil
    }

    /// Where the file with an identifier still is on the disk that holds `zone`'s folder.
    func keptFiles(in zone: SyncZone) -> (UInt64) -> String? {
        guard case .workspace(let workspace) = zone, let root = registry.intactDirectory(for: workspace) else {
            return { _ in nil }
        }
        return { WorkspaceScanner.file($0, onVolumeOf: root)?.path }
    }

    /// `zone`'s claimed files, empty without a claim source; `nil` while they can't be known (`SyncClaimSource.claims`).
    func claims(in zone: SyncZone) -> [SyncRecordID: SyncBaseStore.Entry]? {
        guard case .workspace(let id) = zone, let claimSource else {
            return [:]
        }
        return claimSource.claims(in: id)
    }

    /// Whether a claimed file is at `path`, as the disk spells it but for case; `nil` while claims can't be known.
    func isClaimed(_ path: String, in zone: SyncZone) -> Bool? {
        let path = path.lowercased()
        return claims(in: zone).map { $0.values.contains { $0.path.lowercased() == path } }
    }

    /// Another Mac's file arriving where a file no record holds is: beside it when it's claimed, and held (`false`) while
    /// claims can't be known, since one never synced merges with it once they are; `nil` when it isn't claimed.
    func placeBesideClaim(_ place: FilePlacement) -> Bool? {
        guard let claimed = isClaimed(place.files.onDisk(place.target), in: place.id.zone) else {
            return false
        }
        guard claimed else {
            return nil
        }
        let beside = place.files.freePath(beside: place.target)
        guard place.files.write(place.incoming, at: beside, id: place.id) else {
            return false
        }
        besideClaims[place.id] = BesideClaim(target: place.target, beside: beside)
        return true
    }

    /// Moves each file placed beside a claimed one back to its own path, once a sync's private fetch succeeded and its
    /// shared one (`sharedFetched`) let go of what's there, as of a lost note's copy here that another Mac kept as the
    /// person's own: its new name would go to every Mac. Until such a sync, its save waits (`mayGoOut`).
    func settleBesideClaims(sharedFetched: Bool) {
        guard let store, !fetchFailed, sharedFetched else {
            return
        }
        for (id, place) in besideClaims {
            besideClaims[id] = nil
            guard case .workspace(let here) = id.zone, isClaimed(place.target, in: id.zone) == false, store.entry(id)?.path == place.beside,
                  let root = registry.intactDirectory(for: here),
                  WorkspaceScanner.item(at: root.appendingPathComponent(place.target), path: place.target) == nil else {
                continue
            }
            let files = files(store, in: root)
            // A listing made before the move would take the file back to where it was.
            appliedGeneration[id.zone, default: 0] += 1
            if let moved = files.move(place.beside, to: place.target) {
                files.setEntry(id, path: moved)
                queueIfDiffering(id)
            }
        }
    }

    /// Which of `own`, this sync's, and `claims` a server has.
    func agreed(_ own: some Sequence<SyncRecordID>, claims: [SyncRecordID: SyncBaseStore.Entry]) -> Set<SyncRecordID> {
        Set(own.filter { store?.base($0) != nil }).union(claims.keys)
    }

    /// `items` without the claimed files, each claim following its file by path or file identifier, nor any folder
    /// that holds only them and that this sync never had; `nil` while claims can't be known.
    func unclaimed(_ items: [ScannedItem], in zone: SyncZone, entries: [SyncRecordID: SyncBaseStore.Entry]) -> [ScannedItem]? {
        guard let claims = claims(in: zone) else {
            return nil
        }
        guard case .workspace(let workspace) = zone, !claims.isEmpty || vacatedByMoves[workspace] != nil else {
            return items
        }
        let ownEntries = entries.filter { $0.key.name != SyncRecordID.workspaceName }
        let own = ownEntries.values
        let ownPaths = Set(own.map { $0.path.lowercased() })
        let ownFileIDs = Set(own.compactMap(\.fileID))
        let claimedFileIDs = Set(claims.values.compactMap(\.fileID))
        // What this sync holds, where it moved from or still is, stays its own; a claimed file at a path an entry holds,
        // gone since, as one placed or renamed there before a compare saw the deletion, is the claim's.
        let candidates = items.filter { item in
            let fileID = item.fileID.map { (ownFileIDs.contains($0), claimedFileIDs.contains($0)) }
            return !item.isFolder && fileID?.0 != true && (!ownPaths.contains(item.path.lowercased()) || fileID?.1 == true)
        }
        // A claimed file at a claim's path goes to the claim its identifier names, as one moved over another; the rest as
        // `SyncItemMatcher` does. Never by content: a copy the person made of a shared note, its original trashed, is
        // theirs.
        let claimPaths = Set(claims.values.map { $0.path.lowercased() })
        let byFileID = Dictionary(claims.compactMap { id, entry in entry.fileID.map { ($0, id) } }) { first, _ in first }
        var matched: [SyncRecordID: ScannedItem] = [:]
        for item in candidates where claimPaths.contains(item.path.lowercased()) {
            if let id = item.fileID.flatMap({ byFileID[$0] }), matched[id] == nil {
                matched[id] = item
            }
        }
        let taken = Set(matched.values.map(\.path))
        let matcher = SyncItemMatcher(
            items: candidates.filter { !taken.contains($0.path) }, entries: claims.filter { matched[$0.key] == nil },
            shared: sharedNotes(of: ownEntries.keys, claims: claims), agreed: agreed(ownEntries.keys, claims: claims),
            others: ownEntries, listing: items, byContent: false, kept: keptFiles(in: zone)
        )
        matched.merge(matcher.matched) { first, _ in first }
        var found: [SyncRecordID: SyncBaseStore.Entry?] = [:]
        for (id, item) in matched {
            let entry = SyncBaseStore.Entry(item, at: item.path, digest: item.digest)
            if claims[id] != entry {
                found[id] = entry
            }
        }
        for id in matcher.vanished.keys {
            found[id] = .some(nil)
        }
        if !found.isEmpty {
            claimSource?.claimsFound(found, in: workspace, movedHere: true)
        }
        let claimed = Set(matched.values.map { $0.path.lowercased() })
        let rest = items.filter { $0.isFolder || !claimed.contains($0.path.lowercased()) }
        // A claim not found yet counts too: an image's folder is made before its copy, which may take long. So does one
        // moved away, till the folders it left go: they would otherwise be taken for the person's own.
        let claimedPaths = claimed.union(claimPaths).union(vacatedByMoves[workspace] ?? [])
        let onlyClaims = Self.foldersHoldingOnly(claimedPaths, among: rest, own: ownPaths, ownFileIDs: ownFileIDs)
        return rest.filter { !($0.isFolder && onlyClaims.contains($0.path.lowercased())) }
    }

    /// Follows an item's move by this sync, or by the person here (`itemMoved`, `movedHere`), for the claimed files it
    /// carried from `old` to `new`: one at exactly `old`, and with `contents`, those under it.
    func moveClaims(at old: String, to new: String, in zone: SyncZone, contents: Bool = true, movedHere: Bool = false) {
        guard case .workspace(let workspace) = zone, let claims = claims(in: zone), !claims.isEmpty else {
            return
        }
        let depth = Self.depth(old)
        let old = old.lowercased()
        var found: [SyncRecordID: SyncBaseStore.Entry?] = [:]
        for (id, entry) in claims {
            let path = entry.path.lowercased()
            // One missing from `old` isn't what moved from there.
            guard path == old && entry.isMissing != true || contents && path.hasPrefix(old + "/") else {
                continue
            }
            var moved = entry
            moved.path = ([new] + entry.path.split(separator: "/").dropFirst(depth).map(String.init)).joined(separator: "/")
            found[id] = moved
        }
        if !found.isEmpty {
            claimSource?.claimsFound(found, in: workspace, movedHere: movedHere)
        }
    }

    /// Whether the folder at `path` holds claimed files and nothing else at any depth; `false` when it can't be listed.
    func holdsOnlyClaims(_ path: String, root: URL, in zone: SyncZone) -> Bool {
        guard let claims = claims(in: zone), !claims.isEmpty else {
            return false
        }
        var failed = false
        let folder = root.appendingPathComponent(path, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles, errorHandler: { _, _ in
                failed = true
                return false
            }
        ) else {
            return false
        }
        let claimed = Set(claims.values.map { $0.path.lowercased() })
        let depth = folder.standardizedFileURL.pathComponents.count
        var items = [ScannedItem(path: path, isFolder: true)]
        var found: Set<String> = []
        for case let url as URL in enumerator {
            let item = ScannedItem(
                path: ([path] + url.standardizedFileURL.pathComponents.dropFirst(depth)).joined(separator: "/"),
                isFolder: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            )
            if !item.isFolder, claimed.contains(item.path.lowercased()) {
                found.insert(item.path.lowercased())
            } else {
                items.append(item)
            }
        }
        return !failed && Self.foldersHoldingOnly(found, among: items, own: [], ownFileIDs: []).contains(path.lowercased())
    }

    /// The folders among `items` (lowercased paths) holding a claimed file and nothing else at any depth, that no entry
    /// names by path or file identifier: made for what's claimed, they'd go out empty.
    private static func foldersHoldingOnly(
        _ claimed: Set<String>, among items: [ScannedItem], own: Set<String>, ownFileIDs: Set<UInt64>
    ) -> Set<String> {
        let ancestors = { (path: String) -> [String] in
            let parts = path.split(separator: "/").dropLast()
            return parts.indices.map { parts[...$0].joined(separator: "/") }
        }
        let holdingClaims = Set(claimed.flatMap(ancestors))
        let holdingFiles = Set(items.filter { !$0.isFolder }.flatMap { ancestors($0.path.lowercased()) })
        var holdingKept: Set<String> = []
        var only: Set<String> = []
        // Deepest first, so each folder's own are settled before it.
        for folder in items.filter(\.isFolder).sorted(by: { depth($0.path) > depth($1.path) }) {
            let path = folder.path.lowercased()
            let isOwn = own.contains(path) || (folder.fileID.map(ownFileIDs.contains) ?? false)
            if !isOwn, holdingClaims.contains(path), !holdingFiles.contains(path), !holdingKept.contains(path) {
                only.insert(path)
            } else {
                holdingKept.formUnion(ancestors(path))
            }
        }
        return only
    }
}

/// Where a file placed beside a claimed one goes, and where it went.
struct BesideClaim {
    let target: String
    let beside: String
}
