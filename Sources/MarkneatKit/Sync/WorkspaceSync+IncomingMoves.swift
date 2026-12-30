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
    ///   it was or renamed, goes where the folder did, agreed there (with the version's path as `movedFrom`) until a
    ///   version from there follows (`sendCarriedOff`); unless a folder is at that place again, or arrives there in this
    ///   fetch (`arriving`, lowercased), as one made there since that the item was moved into; or this Mac moved another
    ///   folder that the others still have there, which takes the item along instead, as below.
    /// - One placed inside a folder moved here since it was last agreed, or since other Macs took it along (`folders`),
    ///   whether new, held there already, or moved there by the other Mac, goes where the folder is, agreed where the version
    ///   named it, so this Mac sends it again from there with the folder's move; unless a folder agreed at the old place is
    ///   there again, or arrives there in this fetch, as one another Mac made there. One this Mac made or moved there since
    ///   doesn't count: the item follows the folder the other Mac put it in. A deeper folder back where it was agreed keeps
    ///   what's placed in it (`FolderPlaces.movedHere`).
    /// - One placed inside a folder by where it was before a move agreed here (`SyncBaseStore.earlierFolders`), as a Mac
    ///   that hadn't seen the move adds or moves one there, goes where the folder is here, agreed where the version named it;
    ///   unless a folder is at that place here, or arrives there in this fetch, as one made there since, or that Mac had
    ///   seen the move (`isMovedBack`). When a folder moved here held that place too, the deeper of the two decides. For an
    ///   item the folder took along, one other Macs don't know of there doesn't count (`placeCarried`).
    func placement(of path: String, for id: SyncRecordID, folders: FolderPlaces, root: URL, arriving: Set<String> = []) -> Placement {
        let asNamed = Placement(target: path, agreed: path)
        guard let store else {
            return asNamed
        }
        let parent = (path as NSString).deletingLastPathComponent
        let movedHere = folders.movedHere(holding: path)
        // Not when the version names the folder's place now, as one moved only in case does, which every item in it would
        // otherwise look for among every entry.
        if let base = store.base(id), let movedFrom = base.movedFrom, let followed = base.path,
           (movedFrom as NSString).deletingLastPathComponent.lowercased() == parent.lowercased(),
           (followed as NSString).deletingLastPathComponent != parent,
           movedHere?.old.lowercased() != parent.lowercased() {
            let placeTaken = arriving.contains(parent.lowercased())
                || store.entries(in: id.zone).values.contains { $0.isFolder && $0.path.lowercased() == parent.lowercased() }
            let target = ((followed as NSString).deletingLastPathComponent as NSString).appendingPathComponent((path as NSString).lastPathComponent)
            // Into wherever this Mac moved the folder since.
            let here = folders.movedHere(holding: target)?.new ?? target
            // The Mac that saved the folder is the one to send it again (`sendCarriedOff`), so it sends what others put in it
            // too: the version's own Mac may not know the folder went.
            let holdsSaved = store.folder(holding: here, in: id.zone).flatMap(store.base)?.isSavedHere
            return placeTaken ? asNamed : Placement(target: here, agreed: target, movedFrom: path, isSentAgain: holdsSaved)
        }
        if let target = placeCarried(path, for: id, folders: folders, arriving: arriving) {
            return Placement(target: target, agreed: path)
        }
        if let (old, new) = folders.movedEarlier(holding: path), old.count > movedHere?.old.count ?? 0,
           !folders.here.contains(old.lowercased()), !arriving.contains(old.lowercased()), !isMovedBack(id, to: path) {
            return Placement(target: new, agreed: path)
        }
        guard let (old, new) = movedHere else {
            return asNamed
        }
        // Not a link to one, which this folder went beside (`besideAFile`).
        if WorkspaceScanner.item(at: root.appendingPathComponent(old), path: old)?.isFolder == true,
           folders.agreed.contains(old.lowercased()) || arriving.contains(old.lowercased()) {
            return asNamed
        }
        return Placement(target: new, agreed: path)
    }

    /// Where an item goes that a folder this Mac moved, a move now agreed, took along (`Base.carriedTo`), when a version still
    /// places it in the folder's old place: along with the folder, since only a Mac that hadn't heard says so while the
    /// others know of no folder there.
    private func placeCarried(_ path: String, for id: SyncRecordID, folders: FolderPlaces, arriving: Set<String>) -> String? {
        guard let store, let base = store.base(id), let agreed = base.path, let carried = base.carriedTo, store.entry(id)?.path != agreed else {
            return nil
        }
        let (parent, name) = ((path as NSString).deletingLastPathComponent.lowercased(), (path as NSString).lastPathComponent)
        guard parent == (agreed as NSString).deletingLastPathComponent.lowercased(), !arriving.contains(parent),
              store.folders(agreedAt: parent, in: id.zone).isEmpty else {
            return nil
        }
        let target = ((carried as NSString).deletingLastPathComponent as NSString).appendingPathComponent(name)
        return folders.movedHere(holding: target)?.new ?? target
    }

    /// Whether a version placing `id` at `path`, in a folder by where it was before a move, was made knowing the move: the
    /// server already had `id` where the folder went, so the folder named is another, still to arrive. Not where it was only
    /// before the folder left and came back (`Base.broughtTo`).
    private func isMovedBack(_ id: SyncRecordID, to path: String) -> Bool {
        guard let store, let base = store.base(id), base.movedFrom == nil, base.broughtTo == nil, let agreed = base.path?.lowercased() else {
            return false
        }
        return store.earlierFolders(holding: path, in: id.zone).contains { folder in
            store.base(folder)?.path.map { agreed.hasPrefix($0.lowercased() + "/") } ?? false
        }
    }

    /// Where `records` place their items, and where each was agreed to be (`folderPlaces(in:for:placingNew:)`).
    func placedPaths(of records: [SyncRecord]) -> [String] {
        records.compactMap(Self.path) + records.compactMap { store?.base($0.id)?.path }
    }

    /// `folderPlaces(in:)`, or `.none` when nothing needs it, as most fetches don't. A folder moved here has a change queued
    /// until it's agreed. Ask again after each change, which can alter the answer.
    func folderPlaces(in zone: SyncZone, for paths: [String], placingNew new: Bool) -> FolderPlaces {
        guard let store else {
            return .none
        }
        let needed = new || store.pendingIDs(in: zone).contains { $0.name.hasPrefix(SyncRecordID.folderPrefix) }
            || paths.contains { !store.earlierFolders(holding: $0, in: zone).isEmpty }
        return needed ? folderPlaces(in: zone) : .none
    }

    /// Whether `id` was moved to `entry` here itself, not only with its folder; or back to where it's agreed, out of a folder
    /// that moved.
    func movedItself(_ id: SyncRecordID, to entry: String, folders: FolderPlaces) -> Bool {
        guard let store, let base = store.base(id), !folders.aside.contains(id) else {
            return false
        }
        guard entry == base.path else {
            guard let theirs = base.carriedTo else {
                return !folders.carried(base.path, to: entry)
            }
            // Moved back into a new folder that was then renamed, it reads as carried from `path`, but not from `theirs`.
            return entry != theirs && !(folders.carried(theirs, to: entry)
                && (folders.carried(base.path, to: entry) || folders.carried(theirs, agreedAt: base.path, to: entry)))
        }
        return base.carriedTo == nil ? folders.movedHere(holding: entry) != nil : store.isOwedBack(id)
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
            guard let base = store.base(id), let agreed = base.path else {
                continue
            }
            // What another Mac puts in it where that has it, before hearing where it is here, belongs in it too.
            if let carried = base.carriedTo, carried != entry.path {
                places.moved.append(MovedFolder(agreed: components(carried), path: entry.path))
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
        /// Folders moved here since they were last agreed, or since other Macs took them along (`SyncBaseStore.Base.carriedTo`).
        var moved: [MovedFolder]
        /// Where folders are agreed to be, lowercased.
        var agreed: Set<String>
        /// Folders by where they were before a move agreed here (`SyncBaseStore.earlierFolders`).
        var earlier: [MovedFolder] = []
        /// Where folders are here, lowercased.
        var here: Set<String> = []
        /// Folders put aside for the moment (`putAside`), and those in them, which would read as moved here themselves.
        var aside: Set<SyncRecordID> = []

        /// The deepest folder moved here that holds `path` by its place in `moved`: that place, as `path` names it, and `path`
        /// under where the folder is now; `nil` when a deeper one that holds it is where it was agreed, as one moved back there.
        func movedHere(holding path: String) -> (old: String, new: String)? {
            guard let folder = Self.deepest(of: moved, holding: path) else {
                return nil
            }
            let components = path.lowercased().split(separator: "/")
            let deeper = (folder.old.split(separator: "/").count + 1)..<components.count
            return deeper.contains { agreed.contains(components.prefix($0).joined(separator: "/")) } ? nil : folder
        }

        /// The deepest folder that held `path` before a move agreed here, as `movedHere` gives one, a deeper one back or not.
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

        /// Whether `entry` is only where its folder's move here carried `base`, rather than moved here itself. The move may be
        /// agreed ahead of what it carried. Once the folder moves again, or another takes its old place, though, what it holds
        /// stays with it.
        func carried(_ base: String?, to entry: String) -> Bool {
            guard let base else {
                return false
            }
            if movedHere(holding: base)?.new == entry {
                return true
            }
            guard let (old, new) = movedEarlier(holding: base), new == entry else {
                return false
            }
            return !here.contains(old.lowercased()) && !moved.contains { entry.hasPrefix($0.path + "/") }
        }

        /// Whether a folder moved here carried an item to `entry` from `theirs`, where others took it within that folder from
        /// `path`. One they took into it from outside, as when this Mac renamed the same folder as they did, is this Mac's move.
        func carried(_ theirs: String, agreedAt path: String?, to entry: String) -> Bool {
            moved.contains { folder in
                let old = folder.agreed.joined(separator: "/") + "/"
                return path?.lowercased().hasPrefix(old) == true && theirs.lowercased().hasPrefix(old)
                    && folder.path + "/" + theirs.split(separator: "/").dropFirst(folder.agreed.count).joined(separator: "/") == entry
            }
        }
    }

    /// A folder by a place other Macs know it at, or did, and where it is here.
    struct MovedFolder {
        /// That place, by lowercased component.
        let agreed: [String]
        /// Where it is here.
        let path: String
    }

    /// Where an item goes here (`target`), and the path agreed of it (`SyncBaseStore.Base.path`, `movedFrom`, `isSentAgain`).
    struct Placement {
        let target: String
        let agreed: String
        var movedFrom: String?
        var isSentAgain: Bool?

        func base(digest: String? = nil, origin: String? = nil) -> SyncBaseStore.Base {
            .init(path: agreed, digest: digest, origin: origin, movedFrom: movedFrom, isSentAgain: isSentAgain)
        }
    }

    /// `records`, each with an entry here, ordered so one moving onto or into a path another is moving away from comes
    /// after it, as a chain of renames makes (`Draft` to `Final`, then `Draft 2` to `Draft`): applied first, it would
    /// find its place taken, and go beside it or take it from the other, or go into the folder leaving and along with
    /// it. A cycle, as two swapping names, goes as it comes. Each goes where `placement` puts it, which for one from a Mac
    /// that hasn't heard of a folder's move here isn't where it says.
    func movingAwayFirst(_ records: [SyncRecord], folders: FolderPlaces, root: URL, arriving: Set<String> = []) -> [SyncRecord] {
        movingAwayFirst(records, from: { store?.entry($0.id)?.path }, to: {
            placement(of: $1, for: $0.id, folders: folders, root: root, arriving: arriving).target
        })
    }

    /// The same for `records` each moving from `place` to `destination`, given the path its version names.
    func movingAwayFirst(
        _ records: [SyncRecord], from place: (SyncRecord) -> String?, to destination: (SyncRecord, String) -> String = { $1 }
    ) -> [SyncRecord] {
        guard records.count > 1 else {
            return records
        }
        return Self.movingAwayFirst(records.map { record in
            (from: place(record)?.lowercased(), to: Self.usablePath(of: record).map { destination(record, $0).lowercased() })
        }).map { records[$0] }
    }

    /// Where a record places its item; `nil` for a path that can't be used, however long someone's client made it.
    private static func usablePath(of record: SyncRecord) -> String? {
        path(of: record).flatMap { SyncFileWriter.isValidPath($0) ? $0 : nil }
    }

    /// The order of `moves` for the same, by index; paths are lowercased.
    private static func movingAwayFirst(_ moves: [(from: String?, to: String?)]) -> [Int] {
        var remaining = Array(moves.indices)
        var ordered: [Int] = []
        while !remaining.isEmpty {
            var ready = freeToMove(remaining, of: moves)
            if ready.isEmpty {
                ready = remaining
            }
            ordered += ready
            remaining.removeAll(where: Set(ready).contains)
        }
        return ordered
    }

    /// Those of `moves` at `remaining` that go onto or into no place another there is still to leave, `waiting` aside.
    private static func freeToMove(_ remaining: [Int], of moves: [(from: String?, to: String?)], but waiting: Set<Int> = []) -> [Int] {
        let leaving = Set(remaining.compactMap { moves[$0].from != moves[$0].to ? moves[$0].from : nil })
        let blocked = Set(remaining.filter { index in
            guard let target = moves[index].to else {
                return false
            }
            let components = target.split(separator: "/")
            return (1...max(components.count, 1)).contains { count in
                let place = components.prefix(count).joined(separator: "/")
                return place != moves[index].from && leaving.contains(place)
            }
        }).union(waiting)
        // What a waiting folder holds waits with it, so it moves inside it rather than ahead of it.
        let held = blocked.compactMap { moves[$0].from.map { $0 + "/" } }
        return remaining.filter { index in
            !blocked.contains(index) && !(moves[index].from.map { from in held.contains(where: from.hasPrefix) } ?? false)
        }
    }

    /// `entries` in the order they go out: folders before what they hold, so another Mac makes each before filling it, and
    /// one leaving a place before another that takes it, or a Mac that got only the other so far would join the two.
    func inSendingOrder(_ entries: [SyncRecordID: SyncBaseStore.Entry]) -> [(key: SyncRecordID, value: SyncBaseStore.Entry)] {
        let byDepth = entries.sorted { (Self.depth($0.value.path), $0.key) < (Self.depth($1.value.path), $1.key) }
        let folders = byDepth.filter(\.value.isFolder)
        let moves = folders.map { (from: placeElsewhere(of: $0.key)?.lowercased(), to: Optional($0.value.path.lowercased())) }
        guard moves.contains(where: { $0.from != nil && $0.from != $0.to }) else {
            return byDepth
        }
        return Self.movingAwayFirst(moves).map { folders[$0] } + byDepth.filter { !$0.value.isFolder }
    }

    /// Which of `records`, folders here, can move next, as `movingAwayFirst` has it; or when none can, as where two swap
    /// names, or one goes into another that takes its name, the one to put aside, if any here is in the way.
    func foldersToMove(_ records: [SyncRecord], folders: FolderPlaces, root: URL, arriving: Set<String>) -> NextFolders {
        var here: Set<Int> = []
        var intoThemselves: Set<Int> = []
        let moves = records.indices.map { index -> (from: String?, to: String?) in
            let id = records[index].id
            guard let path = Self.usablePath(of: records[index]), let entry = store?.entry(id)?.path else {
                return (nil, nil)
            }
            // One moved here stays where it is, so it comes in the order other Macs move it, as in `asOthersMoveFolders`.
            guard !movedItself(id, to: entry, folders: folders) else {
                return ((placeElsewhere(of: id) ?? entry).lowercased(), path.lowercased())
            }
            let target = placement(of: path, for: id, folders: folders, root: root, arriving: arriving).target
            let move = (from: entry.lowercased(), to: target.lowercased())
            if Self.isFolder(root.appendingPathComponent(entry)) {
                here.insert(index)
                if move.to.hasPrefix(move.from + "/"), !takesIn(target, for: id, root: root, folders: folders) {
                    intoThemselves.insert(index)
                }
            }
            return move
        }
        let ready = Self.freeToMove(Array(moves.indices), of: moves, but: intoThemselves)
        guard ready.isEmpty else {
            return .ready(ready)
        }
        let inTheWay = here.filter { index in
            guard let from = moves[index].from, from != moves[index].to else {
                return false
            }
            return moves.contains { $0.to == from || $0.to?.hasPrefix(from + "/") == true }
        }
        // The outermost, which takes any it holds along.
        let outermost = inTheWay.min { (moves[$0].from?.count ?? 0, $0) < (moves[$1].from?.count ?? 0, $1) }
        return outermost.map(NextFolders.aside) ?? .ready(Array(moves.indices))
    }

    /// By index in the records asked about (`foldersToMove`).
    enum NextFolders {
        case ready([Int])
        /// None is ready until this one makes way.
        case aside(Int)
    }

    /// Where other Macs have an item until they hear of its move here.
    func placeElsewhere(of id: SyncRecordID) -> String? {
        store?.base(id).flatMap { $0.carriedTo ?? $0.path }
    }

    /// The files here that `files`, another Mac's versions, move away from where a folder arrives (`arriving`, lowercased);
    /// not into that folder, as one put in a folder then given its name, which can't be made while the file holds its place:
    /// the folder goes beside it, and the file follows.
    func filesLeaving(_ files: [SyncRecord], from arriving: Set<String>) -> Set<SyncRecordID> {
        guard let store, !arriving.isEmpty else {
            return []
        }
        return Set(files.filter { record in
            guard let entry = store.entry(record.id), arriving.contains(entry.path.lowercased()),
                  let path = Self.path(of: record)?.lowercased() else {
                return false
            }
            let current = entry.path.lowercased()
            return path != current && !path.hasPrefix(current + "/")
        }.map(\.id))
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
