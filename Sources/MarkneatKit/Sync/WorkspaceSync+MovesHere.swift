import Foundation

/// Renames and moves made here with file coordination, as every one Markneat makes is through `CoordinatedFiles.move`
/// (sidebar renames, auto-naming, moves) and other apps' often are (TextEdit's Rename), heard at once through a file
/// presenter on the workspaces' folder rather than at the next compare: the item's entry follows it, so another Mac's
/// change arriving meanwhile applies where it is now. Listing the folder before the apply (`followMovesSinceCompare`)
/// can't match a note Markneat saved, replacing the file and its identifier, and then moved: the change would be written
/// back at the old path, and the moved note go up as new.
extension WorkspaceSync {
    func startHearingMoves() {
        let (moves, continuation) = AsyncStream.makeStream(of: WorkspaceMovePresenter.Move.self)
        let presenter = WorkspaceMovePresenter(directory: registry.directory, moves: continuation)
        NSFileCoordinator.addFilePresenter(presenter)
        movePresenter = presenter
        hearingMoves = Task { [weak self] in
            for await move in moves {
                self?.itemMoved(from: move.old, to: move.new)
            }
        }
    }

    func stopHearingMoves() {
        if let movePresenter {
            NSFileCoordinator.removeFilePresenter(movePresenter)
            movePresenter.finish()
        }
        movePresenter = nil
        hearingMoves?.cancel()
        hearingMoves = nil
    }

    /// Follows an item moved within a workspace that syncs, with everything a folder holds, from entries at or under a path
    /// that holds nothing now; under it alone for a folder no compare has recorded, as one made since. A move heard late,
    /// as each of sync's own is, finds its entries followed already: none at or under where it began, or that place
    /// holding an item again, or one already where it went. One onto a place an entry still claims, as an
    /// item gone since that no compare has seen, is left to the next compare, as is one onto a hidden name, which a
    /// listing skips, as the first half of a case-only rename is (`CoordinatedFiles.temporaryPrefix`), and any in a
    /// workspace whose folder was made again (`InternalWorkspaceRegistry.remadeFolders`), whose entries hold what it had
    /// before until its compare merges with its zone. Moves heard in a row follow in turn, each from where the last left
    /// the entry, though the item went on since.
    ///
    /// It queues nothing, and the zone's changes queued before wait (`Records.followedMoves`, `mayGoOut`), until the next
    /// compare, or the listing before a fetch applies (`followMovesSinceCompare`), so what moved goes out after a fetch, as
    /// before. Sent sooner, as `CKSyncEngine` sends on its own, a folder's move could go ahead of the fetch, and another
    /// Mac's rename of a note in it, then met as a conflict, would be taken for the note moving here.
    ///
    /// The app tells its own moves as it makes them, as which notes its link follows leave as written goes by where shared
    /// files are; the presenter's later hearing then finds nothing left at `old`.
    public func itemMoved(from old: URL, to new: URL) {
        movesHeard += 1
        guard let store, let (workspace, from) = workspaceItem(at: old), let (destination, path) = workspaceItem(at: new),
              destination == workspace, !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }), isSyncable(workspace),
              !registry.remadeFolders.contains(workspace), let root = registry.intactDirectory(for: workspace),
              WorkspaceScanner.item(at: root.appendingPathComponent(from), path: from) == nil else {
            return
        }
        let zone = SyncZone.workspace(workspace)
        store.travelledMoved(from: from, to: path, in: zone)
        let entries = store.entries(in: zone).filter { $0.key.name != SyncRecordID.workspaceName }
        let (source, target) = (from.lowercased(), path.lowercased())
        let zoneClaims = claims(in: zone) ?? [:]
        let isTaken = entries.values.contains { $0.path.lowercased() == target || $0.path.lowercased().hasPrefix(target + "/") }
        // Claimed files follow too, even one moved alone, which no entry names. Not onto a file of this account's own, whose
        // place would then be read as neither's.
        if !isTaken, zoneClaims.values.contains(where: { $0.path.lowercased() == source || $0.path.lowercased().hasPrefix(source + "/") }),
           !zoneClaims.values.contains(where: { $0.path.lowercased() == target || $0.path.lowercased().hasPrefix(target + "/") }) {
            moveClaims(at: from, to: path, in: zone, movedHere: true)
            appliedGeneration[zone, default: 0] += 1
        }
        let own = entries.filter { $0.value.path.lowercased() == source }.min { $0.key < $1.key }
        // Only while its folder's entry is still where it was: sync's own moves, heard here too, moved it first.
        if own?.value.isFolder == true {
            placementsFollow([(old: from, new: path)], in: workspace)
        }
        var moved = own.map { [($0.key, $0.value)] } ?? []
        // A folder no compare has recorded, as one made since, still carries the entries of what moved into it.
        if own?.value.isFolder != false {
            moved += entries.filter { $0.value.path.lowercased().hasPrefix(source + "/") }.map { ($0.key, $0.value) }
        }
        guard !moved.isEmpty, !isTaken else {
            return
        }
        let depth = from.split(separator: "/").count
        for (id, entry) in moved {
            var followed = entry
            followed.path = ([path] + entry.path.split(separator: "/").dropFirst(depth).map(String.init)).joined(separator: "/")
            store.setEntry(id, followed)
        }
        store.notePlaced(moved.map(\.0), in: zone)
        // A listing under way is stale now (`reconcile`): applied, it would take the item for a new one, and its own gone.
        appliedGeneration[zone, default: 0] += 1
        store.setFollowedMoves(true, in: zone)
        SyncLog.logger.info("Followed a move made here before comparing")
        publishSharedNotes(in: zone)
        publishPins()
        dirtyWorkspaces.insert(workspace)
        scheduleLocalSync()
    }

    /// The workspace `url` is in, and its path there.
    func workspaceItem(at url: URL) -> (WorkspaceID, String)? {
        let path = Self.canonicalPath(of: url)
        let workspaces = registry.directory.canonicalFilePath + "/"
        guard path.hasPrefix(workspaces) else {
            return nil
        }
        let components = path.dropFirst(workspaces.count).split(separator: "/", maxSplits: 1).map(String.init)
        let isNamed = { (workspace: InternalWorkspace) in workspace.folderName.compare(components[0], options: .caseInsensitive) == .orderedSame }
        guard components.count == 2, let workspace = registry.workspaces.first(where: isNamed) else {
            return nil
        }
        return (workspace.id, components[1])
    }

    /// `url`'s path with symbolic links such as `/var` resolved through the nearest folder above it that's still there,
    /// since the item, and the folders it was in, may be gone.
    private static func canonicalPath(of url: URL) -> String {
        var folder = url.deletingLastPathComponent()
        var rest = [url.lastPathComponent]
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 {
            rest.insert(folder.lastPathComponent, at: 0)
            folder = folder.deletingLastPathComponent()
        }
        return ([folder.canonicalFilePath] + rest).joined(separator: "/")
    }
}

/// Hears of every coordinated move under the workspaces' folder, in the order they're reported, for sync to follow on
/// the main actor (`WorkspaceSync.itemMoved`). It never waits for the main actor: sync makes its own moves there, and a
/// coordinated move waits on every presenter.
final class WorkspaceMovePresenter: NSObject, NSFilePresenter, Sendable {
    struct Move: Sendable {
        let old: URL
        let new: URL
    }

    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue
    private let moves: AsyncStream<Move>.Continuation

    init(directory: URL, moves: AsyncStream<Move>.Continuation) {
        presentedItemURL = directory
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.afollestad.markneat.sync-move-presenter"
        presentedItemOperationQueue = queue
        self.moves = moves
    }

    func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        moves.yield(Move(old: oldURL, new: newURL))
    }

    func finish() {
        moves.finish()
    }
}
