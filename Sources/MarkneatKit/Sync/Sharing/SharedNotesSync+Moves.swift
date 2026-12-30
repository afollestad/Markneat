import Foundation

extension WorkspaceSync {
    /// Moves the note at `document`, which another person shares with this account, into `folder`, on every Mac of the
    /// account, with its media at the same paths beside it: in a folder there named after it should any land on something.
    /// Its links stay as written, as a rewrite would change it for everyone. `nil` for any other note, or a folder outside
    /// the workspaces that sync. The folders it left stay until `removeFoldersEmptied(by:)`.
    public func moveSharedNote(at document: URL, into folder: URL) -> SharedNoteMoved? {
        shared?.move(at: document, into: folder)
    }

    /// Removes the folders `moved` left empty that no sync holds, which sync leaves out till then. Once links elsewhere
    /// followed the note: a wiki link's old path can't be placed in a folder that's gone.
    public func removeFoldersEmptied(by moved: SharedNoteMoved) {
        guard let vacated = moved.vacated else {
            return
        }
        let left = vacatedByMoves[vacated.workspace]?.subtracting(vacated.paths.map { $0.lowercased() }) ?? []
        vacatedByMoves[vacated.workspace] = left.isEmpty ? nil : left
        shared?.removeEmptiedFolders(above: vacated.paths, in: vacated.folder, workspace: vacated.workspace, below: vacated.top)
        // A listing begun before they went would take them for the person's own.
        claimsChanged(in: vacated.workspace)
    }

    /// Whether `document` is a note another person shares with this account, which moves only through its share
    /// (`moveSharedNote(at:into:)`).
    public func isSharedNote(_ document: URL) -> Bool {
        shared?.sharedNote(at: document) != nil
    }

    /// Every note other people share with this account, where it is here.
    public func sharedNoteFiles() -> [URL] {
        shared?.noteFiles() ?? []
    }

    /// The files of the note another person shares with this account at `document`, but for it, where they are here.
    public func sharedFiles(of document: URL) -> [URL] {
        shared?.files(of: document) ?? []
    }

    /// The note another person shares with this account whose files `item` is or holds, if any, but for that note itself.
    public func sharedNote(holding item: URL) -> URL? {
        shared?.sharedNote(holding: item)
    }
}

/// Where a shared note went (`WorkspaceSync.moveSharedNote(at:into:)`).
public struct SharedNoteMoved: Sendable {
    /// The note, where it is now.
    public let landed: URL
    /// Where each of its files that moved went, by where it was.
    public let files: [URL: URL]
    let vacated: VacatedFiles?
}

/// Where a shared note's files were in the workspace they left, whose folders may be empty now.
struct VacatedFiles: Sendable {
    let paths: [String]
    /// The note's folder, relative to `folder`: it and those above stay, as any may be the person's, and sync holds none
    /// that has held only shared files.
    let top: String
    let folder: URL
    let workspace: WorkspaceID
}

extension SharedNotesSync {
    func move(at document: URL, into folder: URL) -> SharedNoteMoved? {
        guard let store, let note = sharedNote(at: document), let notePath = store.base(note.root)?.path else {
            return nil
        }
        for workspace in sync.registry.workspaces.map(\.id) where sync.isSyncable(workspace) {
            guard let top = sync.registry.intactDirectory(for: workspace), let inside = WorkspacePaths.relativePath(of: folder, in: top) else {
                continue
            }
            let target = SharePlacement(workspace: workspace, folder: inside)
            let here = store.entry(note.root).map { ($0.path as NSString).deletingLastPathComponent }
            let before = files(of: note.root)
            var vacated: VacatedFiles?
            if target.workspace != note.workspace || target.folder != here {
                followReplaced(of: note.root)
                let placement = freePlacement(for: note.root, notePath: notePath, at: target, folder: top)
                let (touched, left) = relocateLeavingFolders(note.root, to: placement)
                vacated = left
                left.map { sync.vacatedByMoves[$0.workspace, default: []].formUnion($0.paths.map { $0.lowercased() }) }
                claimsChanged(in: touched)
                sync.setPlacement(placement, of: note.root)
            }
            let after = files(of: note.root)
            guard let landed = after[note.root] else {
                return nil
            }
            let moved = before.compactMap { id, url in after[id].flatMap { $0 == url ? nil : (url, $0) } }
            return SharedNoteMoved(landed: landed, files: Dictionary(moved) { first, _ in first }, vacated: vacated)
        }
        return nil
    }

    func noteFiles() -> [URL] {
        guard sync.syncsWorkspaces else {
            return []
        }
        return placedRoots.compactMap { root in
            guard let placed = placed(root), let top = sync.registry.intactDirectory(for: placed.workspace),
                  let path = notePath(of: root) else {
                return nil
            }
            return top.appendingPathComponent(path)
        }
    }

    /// Where the note `root` is in its workspace; `nil` while it's missing there, when what's at its path is another file.
    func notePath(of root: SyncRecordID) -> String? {
        store?.entry(root).flatMap { $0.isMissing == true ? nil : $0.path }
    }

    func files(of document: URL) -> [URL] {
        guard let here = sharedNote(at: document) else {
            return []
        }
        return members(of: here.root).filter { $0 != here.root }.compactMap { store?.entry($0) }.filter { $0.isMissing != true }
            .map { here.folder.appendingPathComponent($0.path) }
    }

    func sharedNote(holding item: URL) -> URL? {
        guard sync.syncsWorkspaces else {
            return nil
        }
        for workspace in sync.registry.workspaces.map(\.id) where sync.isSyncable(workspace) {
            guard let top = sync.registry.intactDirectory(for: workspace), let path = WorkspacePaths.relativePath(of: item, in: top) else {
                continue
            }
            let entries = entries(in: workspace).filter { $0.value.isMissing != true }
            let held = entries.filter { id, entry in
                let own = entry.path.lowercased()
                return (own == path.lowercased() && root(of: id) != id) || own.hasPrefix(path.lowercased() + "/")
            }
            let root = held.keys.sorted().lazy.compactMap { self.root(of: $0) }.first
            return root.flatMap { entries[$0] }.map { top.appendingPathComponent($0.path) }
        }
        return nil
    }

    /// Where each of `root`'s files is here.
    private func files(of root: SyncRecordID) -> [SyncRecordID: URL] {
        guard let placed = placed(root), let top = sync.registry.intactDirectory(for: placed.workspace) else {
            return [:]
        }
        var files: [SyncRecordID: URL] = [:]
        for id in members(of: root) {
            files[id] = store?.entry(id).map { top.appendingPathComponent($0.path) }
        }
        return files
    }

    /// Another of the account's Macs put `root` elsewhere: its files here follow when that workspace syncs here.
    func follow(_ root: SyncRecordID) {
        // First: a folder it finds renamed here takes the account's placement along.
        followReplaced(of: root)
        guard let agreed = sync.placement(of: root), let placed = placed(root), placed != agreed, sync.isSyncable(agreed.workspace),
              let folder = sync.registry.intactDirectory(for: agreed.workspace), let notePath = store?.base(root)?.path else {
            return
        }
        // Beside what they'd land on, here alone: the account's placement stays the one the person chose.
        claimsChanged(in: relocate(root, to: freePlacement(for: root, notePath: notePath, at: agreed, folder: folder), following: true))
    }

    /// Moves `root`'s files to `placement`; the workspaces whose claims changed. `following` another Mac, the note's
    /// folder goes too when no sync holds it: following made it here.
    func relocate(_ root: SyncRecordID, to placement: SharePlacement, following: Bool = false) -> Set<WorkspaceID> {
        let (touched, vacated) = relocateLeavingFolders(root, to: placement)
        vacated.map { removeEmptiedFolders(above: $0.paths, in: $0.folder, workspace: $0.workspace, below: following ? "" : $0.top) }
        return touched
    }

    /// `relocate`, leaving the folders its files left, which may be empty now.
    private func relocateLeavingFolders(_ root: SyncRecordID, to placement: SharePlacement) -> (Set<WorkspaceID>, VacatedFiles?) {
        followReplaced(of: root)
        guard let store, let from = placed(root), let source = sync.registry.intactDirectory(for: from.workspace),
              let destination = sync.registry.intactDirectory(for: placement.workspace) else {
            return ([], nil)
        }
        let inFolder = { (folder: String, path: String) in folder.isEmpty ? path : folder + "/" + path }
        // Where each moved file was placed, not where it was: the folders the person moved one into are theirs.
        var vacated: [String] = []
        let (paths, inside) = (relativePaths(of: root, into: placement.workspace), relativePaths(of: root))
        isRelocating = true
        defer { isRelocating = false }
        for (id, path) in paths.sorted(by: { $0.key < $1.key }) {
            guard var entry = store.entry(id) else {
                continue
            }
            let target = inFolder(placement.folder, path)
            guard placement.workspace != from.workspace || entry.path != target else {
                continue
            }
            let url = destination.appendingPathComponent(target)
            try? CoordinatedFiles.makeFolder(url.deletingLastPathComponent())
            // Past a link, what's there is the person's own, as is another file at its place.
            if !SyncFileWriter.isPastLink(entry.path, in: source), !sync.isReplaced(entry, of: id, in: from.workspace),
               (try? CoordinatedFiles.move(source.appendingPathComponent(entry.path), to: url)) != nil {
                vacated.append(inFolder(from.folder, path))
                sync.host?.fileMoved(from: entry.path, in: from.workspace, to: target, in: placement.workspace)
                if let marksDownload = sync.marksDownload, SyncFileWriter.isMarkedDownload(url) {
                    SyncFileWriter.packages(around: url, in: destination).forEach(marksDownload)
                }
            } else if inside[id] == nil {
                // No fetch would bring it here (`applyShare`), so its place would be left to name a file of the person's own.
                store.setEntry(id, nil)
                continue
            }
            // One that didn't move is missed there, and fetched again (`claimsFound`).
            entry.path = target
            store.setEntry(id, entry)
        }
        if placement.workspace != from.workspace {
            // Left where it was, its place would name a file of the person's own there.
            members(of: root).filter { paths[$0] == nil }.forEach { store.setEntry($0, nil) }
        }
        setPlaced(placement, of: root)
        // At once: moved files that a crash left recorded where they were would go up as the person's own.
        store.save()
        // One named after the note is the folder `freePlacement` made it, which goes too.
        let stem = store.base(root)?.path.map(Self.folderStem)
        let made = stem.map { FileNames.isVariant((from.folder as NSString).lastPathComponent, of: $0) } == true
        let top = made ? (from.folder as NSString).deletingLastPathComponent : from.folder
        return ([from.workspace, placement.workspace], VacatedFiles(paths: vacated, top: top, folder: source, workspace: from.workspace))
    }

    /// The name of the folder made for the note at `notePath`, short: the note's own name in it may be as long, and the two
    /// together longer than a disk takes.
    static func folderStem(for notePath: String) -> String {
        var stem = ((notePath as NSString).lastPathComponent as NSString).deletingPathExtension.decomposedStringWithCanonicalMapping
        let isLong = stem.utf8.count > 120
        while stem.utf8.count > 120 || isLong && stem.last?.isWhitespace == true {
            stem.removeLast()
        }
        // One letter under a hundred marks is longer than that by itself.
        return stem.isEmpty ? "Note" : stem.precomposedStringWithCanonicalMapping
    }

    /// Finds where the person moved `files`, of `root`'s share, before a change to them applies, when one is elsewhere in its
    /// workspace or another file is at its place; `false` when it can't look.
    func followReplaced(_ files: [SyncRecordID], of root: SyncRecordID) -> Bool {
        guard let store, let workspace = placed(root)?.workspace, files.contains(where: { id in
            store.entry(id).map { hasMoved($0, in: workspace) || sync.isReplaced($0, of: id, in: workspace) } == true
        }) else {
            return true
        }
        guard sync.isSyncable(workspace), let folder = sync.registry.intactDirectory(for: workspace) else {
            return false
        }
        return sync.listAgain(.workspace(workspace), root: folder)
    }

    /// The same for all of `root`'s files, before they move or go: another file is left where it is even when it can't look, but one
    /// of theirs that was only saved anew would be too.
    func followReplaced(of root: SyncRecordID) {
        _ = followReplaced(Array(members(of: root)), of: root)
    }

    /// Whether the file of `entry` left its place for another in `workspace`. One gone from there, as to the Trash, just comes
    /// back: listing the folder for it would warn the person of that for nothing.
    private func hasMoved(_ entry: SyncBaseStore.Entry, in workspace: WorkspaceID) -> Bool {
        guard let folder = sync.registry.intactDirectory(for: workspace),
              WorkspaceScanner.item(at: folder.appendingPathComponent(entry.path), path: entry.path) == nil else {
            return false
        }
        return pathNow(of: entry, in: folder) != nil
    }

    /// Where the file of `entry` is in its workspace's `folder` now, by its identifier, which on a restored disk may be
    /// another file's; `nil` when it's gone from there.
    func pathNow(of entry: SyncBaseStore.Entry, in folder: URL) -> String? {
        guard let fileID = entry.fileID, let path = WorkspaceScanner.path(ofFile: fileID, in: folder),
              let item = WorkspaceScanner.item(at: folder.appendingPathComponent(path), path: path), !item.isFolder,
              entry.created == nil || item.created == entry.created else {
            return nil
        }
        return path
    }

    /// Each of `root`'s files' path relative to its note's folder, as `ownerPath` names it, so a rename made here and
    /// not yet sent survives a move. Into another workspace, one the owner has outside that folder, as when they moved the
    /// note alone, goes along by where it is beside the note here, if it's still there.
    func relativePaths(of root: SyncRecordID, into workspace: WorkspaceID? = nil) -> [SyncRecordID: String] {
        guard let store, let notePath = store.base(root)?.path else {
            return [:]
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        var paths: [SyncRecordID: String] = [:]
        var outside: [SyncRecordID: String] = [:]
        let from = placed(root)?.workspace
        let source = workspace == nil || workspace == from ? nil : from.flatMap { sync.registry.intactDirectory(for: $0) }
        let here = store.entry(root).map { ($0.path as NSString).deletingLastPathComponent }
        for id in members(of: root) {
            let (base, entry) = (store.base(id), store.entry(id))
            let path = entry.flatMap { entry in base.flatMap { ownerPath(of: entry, base: $0) } } ?? base?.path
            paths[id] = path.flatMap { Self.relative($0, to: noteFolder) }
            if paths[id] == nil, let entry, let here, let from, let source, FileNames.exists(source.appendingPathComponent(entry.path)),
               !sync.isReplaced(entry, of: id, in: from) {
                outside[id] = Self.relative(entry.path, to: here)
            }
        }
        let taken = Set(paths.values.map { $0.lowercased() })
        return paths.merging(outside.filter { !taken.contains($0.value.lowercased()) }) { own, _ in own }
    }
}
