import Foundation

extension WorkspaceSync {
    /// Moves the note at `document`, which another person shares with this account, into `folder`, on every Mac of the
    /// account, with its media at the same paths beside it: in a folder there named after it should any land on something.
    /// Its links stay as written, as a rewrite would change it for everyone. Where it went; `nil` for any other note, or a
    /// folder outside the workspaces that sync.
    public func moveSharedNote(at document: URL, into folder: URL) -> URL? {
        shared?.move(at: document, into: folder)
    }
}

extension SharedNotesSync {
    func move(at document: URL, into folder: URL) -> URL? {
        guard let store, let note = sharedNote(at: document), let notePath = store.base(note.root)?.path else {
            return nil
        }
        for workspace in sync.registry.workspaces.map(\.id) where sync.isSyncable(workspace) {
            guard let top = sync.registry.intactDirectory(for: workspace), let inside = WorkspacePaths.relativePath(of: folder, in: top) else {
                continue
            }
            let target = SharePlacement(workspace: workspace, folder: inside)
            let here = store.entry(note.root).map { ($0.path as NSString).deletingLastPathComponent }
            if target.workspace != note.workspace || target.folder != here {
                let placement = freePlacement(for: note.root, notePath: notePath, at: target, folder: top)
                claimsChanged(in: relocate(note.root, to: placement))
                sync.setPlacement(placement, of: note.root)
            }
            return store.entry(note.root).map { top.appendingPathComponent($0.path) }
        }
        return nil
    }

    /// Another of the account's Macs put `root` elsewhere: its files here follow when that workspace syncs here.
    func follow(_ root: SyncRecordID) {
        guard let agreed = sync.placement(of: root), let placed = placed(root), placed != agreed, sync.isSyncable(agreed.workspace),
              let folder = sync.registry.intactDirectory(for: agreed.workspace), let notePath = store?.base(root)?.path else {
            return
        }
        // Beside what they'd land on, here alone: the account's placement stays the one the person chose.
        claimsChanged(in: relocate(root, to: freePlacement(for: root, notePath: notePath, at: agreed, folder: folder)))
    }

    /// Moves `root`'s files to `placement`; the workspaces whose claims changed.
    func relocate(_ root: SyncRecordID, to placement: SharePlacement) -> Set<WorkspaceID> {
        guard let store, let from = placed(root), let source = sync.registry.intactDirectory(for: from.workspace),
              let destination = sync.registry.intactDirectory(for: placement.workspace) else {
            return []
        }
        let inFolder = { (folder: String, path: String) in folder.isEmpty ? path : folder + "/" + path }
        // Where each moved file was placed, not where it was: the folders the person moved one into are theirs.
        var vacated: [String] = []
        for (id, path) in relativePaths(of: root).sorted(by: { $0.key < $1.key }) {
            guard var entry = store.entry(id) else {
                continue
            }
            let target = inFolder(placement.folder, path)
            guard placement.workspace != from.workspace || entry.path != target else {
                continue
            }
            let url = destination.appendingPathComponent(target)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? CoordinatedFiles.move(source.appendingPathComponent(entry.path), to: url)) != nil {
                vacated.append(inFolder(from.folder, path))
            }
            // One that didn't move is missed there, and fetched again (`claimsFound`).
            entry.path = target
            store.setEntry(id, entry)
        }
        removeEmptiedFolders(above: vacated, in: source, workspace: from.workspace)
        setPlaced(placement, of: root)
        // At once: moved files that a crash left recorded where they were would go up as the person's own.
        store.save()
        return [from.workspace, placement.workspace]
    }

    /// Each of `root`'s files' path relative to its note's folder, as `ownerPath` names it, so a rename made here and
    /// not yet sent survives a move.
    func relativePaths(of root: SyncRecordID) -> [SyncRecordID: String] {
        guard let store, let notePath = store.base(root)?.path else {
            return [:]
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        var paths: [SyncRecordID: String] = [:]
        for id in members(of: root) {
            let base = store.base(id)
            let path = store.entry(id).flatMap { entry in base.flatMap { ownerPath(of: entry, base: $0) } } ?? base?.path
            paths[id] = path.flatMap { Self.relative($0, to: noteFolder) }
        }
        return paths
    }
}
