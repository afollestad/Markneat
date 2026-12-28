import Foundation

/// Moves another Mac's changes apply over: this Mac's own, made since its last compare, and folders another Mac moved,
/// whose files a version from a Mac that hadn't seen the move still places where they were.
extension WorkspaceSync {
    /// Follows what moved here since the folder was last compared, and queues what differs, as that compare would, once
    /// the fetch touches something that changed here since: an item the compare recorded is gone from its path, the
    /// folder an item arrives in is gone, a folder moved here (`moved`) that an arriving item names is gone from its place
    /// here, something the compare never saw stands where an item arrives, or another file at a shared one's place, whose text would
    /// go out as the shared one's; as after a rename here that the change monitor hasn't brought to a compare yet.
    /// Applied at the old path, the renamed file would be written back there beside it. A zone whose entries followed a move
    /// heard here (`Records.followedMoves`) is listed too, since nothing of it was queued: a folder's move goes with its
    /// files', and a folder made since with what moved into it.
    ///
    /// The folder is listed now, since a fetch applies as it arrives; new files and what's gone here wait for that compare
    /// (`reconcile`), so a folder made again (`InternalWorkspaceRegistry.remadeFolders`) loses nothing. A file another
    /// app saved by replacing it, then moved without coordinating, within one compare's delay, matches nothing and applies as
    /// before; coordinated moves, as all of Markneat's are, are followed as they're made (`itemMoved`). Each check costs a
    /// look at what the fetch touches, and every entry only when that leaves it open. `true` when it listed the folder,
    /// which changes `folderPlaces`.
    func followMovesSinceCompare(
        _ records: [SyncRecord], deletions: [SyncRecordID], in zone: SyncZone, root: URL, moved: [MovedFolder]
    ) -> Bool {
        guard let store, let workspace = zone.workspace, isSyncable(workspace) else {
            return false
        }
        let item = { (path: String) in WorkspaceScanner.item(at: root.appendingPathComponent(path), path: path) }
        let isGone = { (path: String, isFolder: Bool) in item(path)?.isFolder != isFolder }
        let hasLeft = { [self] (id: SyncRecordID) in
            store.entry(id).map { isGone($0.path, $0.isFolder) || isShared(id) && isReplaced($0, of: id, in: workspace) } ?? false
        }
        let items = records.compactMap { record in Self.path(of: record).map { (record, $0) } }
        let paths = items.map(\.1)
        var gone = store.hasFollowedMoves(in: zone)
            || (items.map(\.0.id) + deletions).contains(where: hasLeft)
        if !gone {
            let parents = Set(paths.map { ($0 as NSString).deletingLastPathComponent }).filter { !$0.isEmpty }
            let missing = Set(parents.filter { isGone($0, true) }.map { $0.lowercased() })
            gone = !missing.isEmpty && store.entries(in: zone).values.contains { $0.isFolder && missing.contains($0.path.lowercased()) }
        }
        if !gone, !moved.isEmpty {
            let arriving = paths.map { $0.split(separator: "/").map { $0.lowercased() } }
            gone = moved.contains { folder in arriving.contains { $0.starts(with: folder.agreed) } && isGone(folder.path, true) }
        }
        var appeared = false
        if !gone {
            let unrecorded = items.compactMap { record, path in
                store.entry(record.id)?.path.lowercased() != path.lowercased()
                    && item(path) != nil ? path : nil
            }
            if !unrecorded.isEmpty {
                // Nothing recorded, as once this Mac forgot the zone (`forgetToMerge`): nothing to follow, and every file to read.
                let claimed = Set(store.entries(in: zone).filter { $0.key.name != SyncRecordID.workspaceName }.values.map { $0.path.lowercased() })
                appeared = !claimed.isEmpty && unrecorded.contains { !claimed.contains($0.lowercased()) }
            }
        }
        return (gone || appeared) && listAgain(zone, root: root)
    }

    /// Follows what moved in the zone's folder at `root` since its last compare; `false` when it can't be read.
    func listAgain(_ zone: SyncZone, root: URL) -> Bool {
        guard let store, let listed = WorkspaceScanner.scan(root, known: knownFiles(in: zone)) else {
            return false
        }
        SyncLog.logger.info("Listed a workspace's folder again before applying another Mac's changes")
        applyScan(listed, in: zone, movesOnly: true)
        // A folder's move goes with its files', which would otherwise make it again where it was on other Macs.
        queueDifferences(in: zone)
        store.setFollowedMoves(false, in: zone)
        return true
    }

    /// Where another Mac's version of an item at `path` goes here, and the path agreed of it, when that Mac placed it by a
    /// folder it hadn't seen move; placed as named, it would make the old folder again, left empty once the move reaches
    /// every Mac.
    /// - A version placing the item in the folder it was in before another Mac moved that folder (`Base.movedFrom`), as
    ///   it was or renamed, goes where the folder did, agreed there (with the version's path as `movedFrom`) until the
    ///   mover's own version follows; unless a folder is at that place again, or arrives there in this fetch
    ///   (`arriving`, lowercased), as one made there since that the item was moved into.
    /// - One placed inside a folder moved here since it was last agreed (`folders`), whether new, held there already, or
    ///   moved there by the other Mac, goes where the folder is, agreed where the version named it, so this Mac sends it
    ///   again from there with the folder's move; unless a folder agreed at the old place is there again, or arrives there
    ///   in this fetch, as one another Mac made there. One this Mac made or moved there since doesn't count: the item
    ///   follows the folder the other Mac put it in.
    /// - One placed inside a folder by where it was before a move agreed here (`SyncBaseStore.earlierFolders`), as a Mac
    ///   that hadn't seen the move adds one, goes where the folder is here, agreed where the version named it; unless a
    ///   folder is at that place here, or arrives there in this fetch, as one made there since.
    func placement(of path: String, for id: SyncRecordID, folders: FolderPlaces, root: URL, arriving: Set<String> = []) -> Placement {
        let asNamed = Placement(target: path, agreed: path)
        guard let store else {
            return asNamed
        }
        let parent = (path as NSString).deletingLastPathComponent
        // Not when the version names the folder's place now, as one moved only in case does, which every item in it would
        // otherwise look for among every entry.
        if let base = store.base(id), let movedFrom = base.movedFrom, let followed = base.path,
           (movedFrom as NSString).deletingLastPathComponent.lowercased() == parent.lowercased(),
           (followed as NSString).deletingLastPathComponent != parent {
            let placeTaken = arriving.contains(parent.lowercased())
                || store.entries(in: id.zone).values.contains { $0.isFolder && $0.path.lowercased() == parent.lowercased() }
            let target = ((followed as NSString).deletingLastPathComponent as NSString).appendingPathComponent((path as NSString).lastPathComponent)
            // Into wherever this Mac moved the folder since.
            let here = folders.movedHere(holding: target)?.new ?? target
            return placeTaken ? asNamed : Placement(target: here, agreed: target, movedFrom: path)
        }
        guard let (old, new) = folders.movedHere(holding: path) else {
            if let (old, new) = folders.movedEarlier(holding: path), !folders.here.contains(old.lowercased()),
               !arriving.contains(old.lowercased()) {
                return Placement(target: new, agreed: path)
            }
            return asNamed
        }
        // Not a link to one, which this folder went beside (`besideAFile`).
        if WorkspaceScanner.item(at: root.appendingPathComponent(old), path: old)?.isFolder == true,
           folders.agreed.contains(old.lowercased()) || arriving.contains(old.lowercased()) {
            return asNamed
        }
        return Placement(target: new, agreed: path)
    }

    /// Whether the zone has a folder's change queued, as a folder moved here has until it's agreed, so placing even items
    /// held here already needs `folderPlaces`.
    func queuesFolderChange(in zone: SyncZone) -> Bool {
        store?.pendingIDs(in: zone).contains { $0.name.hasPrefix(SyncRecordID.folderPrefix) } ?? false
    }

    /// The zone's folders as `placement` places items by them, and `carried` reads them, worked out once for all the items
    /// an apply places, each of which would otherwise visit every entry.
    func folderPlaces(in zone: SyncZone) -> FolderPlaces {
        guard let store else {
            return .none
        }
        var places = FolderPlaces.none
        let components = { (path: String) in path.split(separator: "/").map { $0.lowercased() } }
        for (id, entry) in store.entries(in: zone) where entry.isFolder {
            places.here.insert(entry.path.lowercased())
            guard let agreed = store.base(id)?.path else {
                continue
            }
            if agreed == entry.path {
                places.agreed.insert(agreed.lowercased())
            } else {
                places.moved.append(MovedFolder(agreed: components(agreed), path: entry.path))
            }
        }
        for (earlier, id) in store.earlierFolders(in: zone) {
            if let entry = store.entry(id), entry.isFolder {
                places.earlier.append(MovedFolder(agreed: components(earlier), path: entry.path))
            }
        }
        return places
    }

    /// A zone's folders as items are placed by them (`folderPlaces(in:)`).
    struct FolderPlaces {
        static let none = Self(moved: [], agreed: [])
        /// Folders moved here since they were last agreed.
        var moved: [MovedFolder]
        /// Where folders are agreed to be, lowercased.
        var agreed: Set<String>
        /// Folders by where they were before a move agreed here (`SyncBaseStore.earlierFolders`).
        var earlier: [MovedFolder] = []
        /// Where folders are here, lowercased.
        var here: Set<String> = []

        /// The deepest folder moved here that holds `path` by its agreed place: that place, as `path` names it, and `path`
        /// under where the folder is now.
        func movedHere(holding path: String) -> (old: String, new: String)? {
            Self.deepest(of: moved, holding: path)
        }

        /// As `movedHere`, by where folders were before a move agreed here.
        func movedEarlier(holding path: String) -> (old: String, new: String)? {
            Self.deepest(of: earlier, holding: path)
        }

        private static func deepest(of folders: [MovedFolder], holding path: String) -> (old: String, new: String)? {
            let components = path.split(separator: "/")
            let lowercased = components.map { $0.lowercased() }
            let holding = folders.filter { $0.agreed.count < lowercased.count && Array(lowercased.prefix($0.agreed.count)) == $0.agreed }
            guard let folder = holding.max(by: { $0.agreed.count < $1.agreed.count }) else {
                return nil
            }
            let rest = components.dropFirst(folder.agreed.count).joined(separator: "/")
            return (components.prefix(folder.agreed.count).joined(separator: "/"), folder.path + "/" + rest)
        }

        /// Whether `entry` is only where its folder's move here carried `base`, rather than moved here itself.
        func carried(_ base: String?, to entry: String) -> Bool {
            base.flatMap { movedHere(holding: $0)?.new } == entry
        }
    }

    /// A folder moved here since it was last agreed, its entry's path differing from its base's, or one by where it was
    /// before a move agreed here.
    struct MovedFolder {
        /// Its agreed path, or its earlier one, by lowercased component.
        let agreed: [String]
        /// Where it is here.
        let path: String
    }

    /// Where an item goes here (`target`), and the path agreed of it (`SyncBaseStore.Base.path`, `movedFrom`).
    struct Placement {
        let target: String
        let agreed: String
        var movedFrom: String?
    }

    /// `records`, each with an entry here, ordered so one moving onto or into a path another is moving away from comes
    /// after it, as a chain of renames makes (`Draft` to `Final`, then `Draft 2` to `Draft`): applied first, it would
    /// find its place taken, and go beside it or take it from the other, or go into the folder leaving and along with
    /// it. A cycle, as two swapping names, goes as it comes.
    func movingAwayFirst(_ records: [SyncRecord]) -> [SyncRecord] {
        guard let store, records.count > 1 else {
            return records
        }
        // A path that can't be used, however long someone's client made it, goes nowhere.
        let moves = records.map { record in
            let path = Self.path(of: record).flatMap { SyncFileWriter.isValidPath($0) ? $0 : nil }
            return (from: store.entry(record.id)?.path.lowercased(), to: path?.lowercased())
        }
        var remaining = Array(records.indices)
        var ordered: [SyncRecord] = []
        while !remaining.isEmpty {
            let leaving = Set(remaining.compactMap { moves[$0].from != moves[$0].to ? moves[$0].from : nil })
            let blocked = remaining.filter { index in
                guard let target = moves[index].to else {
                    return false
                }
                let components = target.split(separator: "/")
                return (1...max(components.count, 1)).contains { count in
                    let place = components.prefix(count).joined(separator: "/")
                    return place != moves[index].from && leaving.contains(place)
                }
            }
            // What a waiting folder holds waits with it, so it moves inside it rather than ahead of it.
            let waiting = blocked.compactMap { moves[$0].from.map { $0 + "/" } }
            var ready = Set(remaining).subtracting(blocked).filter { index in
                !(moves[index].from.map { from in waiting.contains(where: from.hasPrefix) } ?? false)
            }
            if ready.isEmpty {
                ready = Set(remaining)
            }
            ordered += remaining.filter(ready.contains).map { records[$0] }
            remaining.removeAll(where: ready.contains)
        }
        return ordered
    }

    /// Where a folder's or file's record places it.
    static func path(of record: SyncRecord) -> String? {
        switch record.type {
        case .file:
            SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path
        case .folder:
            SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload)?.path
        default:
            nil
        }
    }
}
