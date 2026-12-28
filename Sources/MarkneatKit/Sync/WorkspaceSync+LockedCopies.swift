import Foundation

/// The plain copies sync keeps of a note, once it's locked: its agreed text for merging (`SyncBaseStore`'s `Bases/`), its
/// links once it's shared (`SyncBaseStore.KeptLinks`), and the one in the backup taken before each account's first sync
/// here, with its images.
extension WorkspaceSync {
    /// Drops the first and seals the others, with each note's own key, for `notes`, locked and with their keys in `keys`,
    /// whether or not sync runs. Left as they were: a backup copy whose note was renamed or moved since, as nothing says
    /// which note it is, and what's kept of a note another person shares (`SharedNotesSync`).
    public func notesLocked(_ notes: [URL], keys: NoteKeyring) async {
        var locked: [WorkspaceID: Set<String>] = [:]
        for note in notes where MarkdownFileStore.isLocked(note) {
            if let (workspace, path) = workspaceItem(at: note) {
                locked[workspace, default: []].insert(path)
            }
        }
        guard !locked.isEmpty else {
            return
        }
        let accounts = accountFolders
        dropBaseContents(of: locked, in: accounts, keys: keys)
        let workspaces = registry.workspaces.compactMap { workspace in
            locked[workspace.id].map { paths in
                LockedCopies(workspace: workspace.id, folderName: workspace.folderName, folder: registry.folder(of: workspace), paths: paths)
            }
        }
        let backups = accounts.map { folder in
            directory.appendingPathComponent(folder, isDirectory: true)
                .appendingPathComponent(SyncBaseStore.backupFolderName, isDirectory: true)
                .appendingPathComponent(registry.directory.lastPathComponent, isDirectory: true)
        }
        await Self.seal(workspaces, in: backups, keys: keys)
    }

    /// The accounts that synced here, by their folders' names, the one signed in among them.
    private var accountFolders: [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { name in
            FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).appendingPathComponent("state.json").path)
        }
    }

    /// Without it, a merge keeps both versions, as it does with a locked one anyway. An entry whose file is gone may be the
    /// note's, renamed or moved while sync was off, so its text and links go too.
    private func dropBaseContents(of locked: [WorkspaceID: Set<String>], in accounts: [String], keys: NoteKeyring) {
        for folder in accounts {
            let isOpen = store?.directory.lastPathComponent == folder
            guard let store = isOpen ? store : SyncBaseStore(directory: directory, folder: folder) else {
                continue
            }
            for workspace in registry.workspaces {
                // A folder that's away would have every file of it gone.
                guard let root = registry.intactDirectory(for: workspace.id) else {
                    continue
                }
                let paths = Set((locked[workspace.id] ?? []).map { $0.lowercased() })
                for (id, entry) in store.entries(in: .workspace(workspace.id)) where !entry.isFolder {
                    let isGone = { !FileManager.default.fileExists(atPath: root.appendingPathComponent(entry.path).path) }
                    if paths.contains(entry.path.lowercased()) || isGone() {
                        store.setBaseContent(nil, for: id)
                        store.sealLinks(of: id, as: try? Data(contentsOf: root.appendingPathComponent(entry.path)), keys: keys)
                    }
                }
                store.sealTravelled(in: .workspace(workspace.id), root: root, locked: paths, keys: keys)
            }
            store.save()
        }
    }

    /// Best effort, as the backup is. A copy may hold another text than its note does now.
    @concurrent
    private static func seal(_ workspaces: [LockedCopies], in backups: [URL], keys: NoteKeyring) async {
        for backup in backups {
            let folders = (try? FileManager.default.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil)) ?? []
            for folder in folders {
                let marked = WorkspaceFolderMarker.read(from: folder)?.id
                let isIts = { (copies: LockedCopies) in marked.map { $0 == copies.workspace } ?? (copies.folderName == folder.lastPathComponent) }
                guard let copies = workspaces.first(where: isIts) else {
                    continue
                }
                for path in copies.paths.sorted() {
                    let copy = folder.appendingPathComponent(path)
                    guard AssetAwareMover.isReallyInside(copy, folder), FileManager.default.fileExists(atPath: copy.path),
                          let key = try? MarkdownFileStore.read(copies.folder.appendingPathComponent(path), keys: keys).form.key else {
                        continue
                    }
                    try? MarkdownFileStore.lock(copy, with: key)
                }
                // Once every note is, or images two of them show would stay readable.
                for path in copies.paths.sorted() {
                    _ = try? AssetAwareMover.sealImages(of: folder.appendingPathComponent(path), in: folder, unsaved: [], keys: keys)
                }
            }
        }
    }
}

extension WorkspaceSync.FilePlacement {
    /// Whether the incoming version is a locked note's and the file at `path` isn't.
    func locksNote(at path: String) -> Bool {
        LockedNoteEnvelope.isLocked(incoming) && !MarkdownFileStore.isLocked(files.root.appendingPathComponent(path))
    }
}

/// One workspace's locked notes, by path, and the names its folder goes by.
private struct LockedCopies: Sendable {
    let workspace: WorkspaceID
    let folderName: String
    let folder: URL
    let paths: Set<String>
}
