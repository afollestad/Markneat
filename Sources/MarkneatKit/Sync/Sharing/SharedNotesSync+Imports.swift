import Foundation
import Synchronization

extension WorkspaceSync {
    /// What takes the images brought into the note at `document` into its share, when another person shares it with this
    /// account; for any other note, or one detached (`SharedNotesSync.isDetached`), what keeps them out of the shares of
    /// this account's notes.
    public func assetClaim(for document: URL) -> (any AssetClaim)? {
        shared?.assetClaim(for: document) ?? linkedNames(around: document)
    }

    /// What the shared notes of the workspace `place` is in link to, there or not; `nil` when none is shared. The links of a
    /// note that `item` is or holds don't count, as they go along. While sync is off, or the account can't be read, it goes
    /// by what was kept, as a name taken then counts once it's back.
    public func linkedNames(around place: URL, besides item: URL? = nil) -> LinkedNames? {
        for workspace in registry.workspaces.map(\.id) {
            guard let folder = registry.intactDirectory(for: workspace),
                  let here = WorkspacePaths.relativePath(of: place, in: folder).map(SharedMedia.key) else {
                continue
            }
            guard let store = store ?? lastAccountFolder().map({ SyncBaseStore(directory: directory, folder: $0) }) else {
                return nil
            }
            let notes = sharedNotes(in: .workspace(workspace), store)
            let going = item.flatMap { WorkspacePaths.relativePath(of: $0, in: folder) }.map(SharedMedia.key)
            var names = LinkedNames(folder: folder)
            // What was read last is out of date otherwise.
            let isRead = isSyncable(workspace)
            for note in notes {
                let path = SharedMedia.key(note.path)
                if let going, path == going || path.hasPrefix(going + "/") {
                    continue
                }
                if isRead, let media = sharedMedia[note.id] {
                    names.paths.formUnion(media.links.compactMap(\.path).map(SharedMedia.key))
                } else if path != here, SharedNotesSync.relative(here, to: (path as NSString).deletingLastPathComponent) != nil {
                    names.isPartial = true
                }
            }
            return notes.isEmpty ? nil : names
        }
        return nil
    }

    /// `linkedNames(around:besides:)` for a note going back to `place`: its own record may not have heard that it left, but
    /// one that's there now is another note's.
    public func linkedNames(restoringTo place: URL) -> LinkedNames? {
        linkedNames(around: place, besides: FileManager.default.fileExists(atPath: place.path) ? nil : place)
    }
}

/// Images brought into notes shared with this account: each joins its note's share as a new file, at the path it would
/// have in its owner's workspace, and goes out as other changes here do (`send`).
extension SharedNotesSync {
    func assetClaim(for document: URL) -> (any AssetClaim)? {
        guard let note = sharedNote(at: document), !isDetached(note.root) else {
            return nil
        }
        // What's at a missing one's place is this account's own.
        let there = entries(in: note.workspace).filter { root(of: $0.key) == note.root && $0.value.isMissing != true }
        let members = there.values.map { $0.path.lowercased() }
        return SharedAssetClaim(
            imports: imports, root: note.root, workspace: note.workspace, folder: note.folder, members: Set(members)
        ) { [weak self] in
            Task { @MainActor in
                self?.takeImports()
            }
        }
    }

    /// The note at `document` that another person shares with this account, and where it is here.
    func sharedNote(at document: URL) -> SharedNoteHere? {
        guard let store, sync.syncsWorkspaces else {
            return nil
        }
        for workspace in sync.registry.workspaces.map(\.id) where sync.isSyncable(workspace) {
            guard let folder = sync.registry.intactDirectory(for: workspace),
                  let path = SharedAssetClaim.path(of: document, in: folder)?.lowercased() else {
                continue
            }
            let there = { self.entries(in: workspace).filter { $0.value.path.lowercased() == path && store.base($0.key)?.shareName != nil } }
            let isIt = { (id: SyncRecordID, entry: SyncBaseStore.Entry) in !self.sync.isReplaced(entry, of: id, in: workspace) }
            var root = there().first(where: isIt)?.key
            // One another app just saved over looks replaced until the folder is listed.
            if root == nil, let saved = there().first(where: { $0.value.isMissing != true })?.key, followReplaced([saved], of: saved) {
                root = there().first(where: isIt)?.key
            }
            return root.map { SharedNoteHere(root: $0, workspace: workspace, folder: folder) }
        }
        return nil
    }

    /// Takes the images claimed since into the store, as files never saved; one whose note is no longer placed where it
    /// went stays this account's own.
    func takeImports() {
        guard let store else {
            _ = imports.take()
            return
        }
        var taken = false
        for claimed in imports.take() where store.base(claimed.id) == nil {
            guard placed(claimed.root)?.workspace == claimed.workspace, let note = store.base(claimed.root), note.shareName != nil,
                  let notePath = note.path, let here = store.entry(claimed.root)?.path,
                  let relative = Self.relative(claimed.path, to: (here as NSString).deletingLastPathComponent) else {
                continue
            }
            let ownerFolder = (notePath as NSString).deletingLastPathComponent
            var base = SyncBaseStore.Base()
            base.path = ownerFolder.isEmpty ? relative : ownerFolder + "/" + relative
            base.name = (claimed.path as NSString).lastPathComponent
            base.parent = claimed.root.name
            store.setBase(claimed.id, base)
            store.setEntry(claimed.id, SyncBaseStore.Entry(path: claimed.path, isFolder: false))
            taken = true
        }
        if taken {
            // At once, as `transport(didFetch:)` saves.
            store.save()
        }
    }

    /// Whether `id` was made here and never saved, so the server has nothing of it.
    func isNew(_ id: SyncRecordID) -> Bool {
        store?.base(id).map { $0.systemFields == nil } ?? false
    }
}

/// The images claimed for notes shared with this account, from whatever thread imports them until the main actor takes
/// them into the store (`SharedNotesSync.takeImports`).
final class SharedImports: Sendable {
    struct Claimed: Sendable {
        let id: SyncRecordID
        let root: SyncRecordID
        let workspace: WorkspaceID
        /// Its path in the workspace here.
        let path: String
        /// Taken again at each compare while it's written, as one may find nothing there yet (`claimsFound`).
        var writing = true
    }

    private let claimed = Mutex<[Claimed]>([])

    func claim(_ claim: Claimed) {
        claimed.withLock { $0.append(claim) }
    }

    func settle(_ path: String, in workspace: WorkspaceID) {
        claimed.withLock { claimed in
            for index in claimed.indices where claimed[index].workspace == workspace && claimed[index].path == path {
                claimed[index].writing = false
            }
        }
    }

    /// Every claim made; those written are forgotten here, the store holding them from now.
    func take() -> [Claimed] {
        claimed.withLock { claimed in
            defer { claimed.removeAll { !$0.writing } }
            return claimed
        }
    }
}

/// `AssetClaim` for this account's own notes: a picture that took a name a shared note still links would join its share.
public struct LinkedNames: AssetClaim {
    let folder: URL
    /// By `SharedMedia.key`, relative to `folder`.
    var paths: Set<String> = []
    /// Whether a shared note that could reach a new picture isn't read, as one locked since the launch, or any with sync off.
    var isPartial = false

    public func holds(_ file: URL) -> Bool {
        true
    }

    public func nameSuffix() -> String? {
        isPartial ? SharedAssetClaim.uniqueSuffix() : nil
    }

    public func reserves(_ file: URL) -> Bool {
        WorkspacePaths.relativePath(of: file, in: folder).map { paths.contains(SharedMedia.key($0)) } ?? false
    }

    public func claim(_ file: URL) {}

    public func settle(_ file: URL) {}
}

/// `AssetClaim` for one note shared with this account.
private struct SharedAssetClaim: AssetClaim {
    let imports: SharedImports
    let root: SyncRecordID
    let workspace: WorkspaceID
    /// The workspace's folder.
    let folder: URL
    /// The share's files here, lowercased paths in the workspace.
    let members: Set<String>
    /// Has the store take what's claimed.
    let taken: @Sendable () -> Void

    func holds(_ file: URL) -> Bool {
        Self.path(of: file, in: folder).map { members.contains($0.lowercased()) } ?? false
    }

    func nameSuffix() -> String? {
        Self.uniqueSuffix()
    }

    static func uniqueSuffix() -> String {
        String(UUID().uuidString.lowercased().prefix(8))
    }

    func reserves(_ file: URL) -> Bool {
        false
    }

    func claim(_ file: URL) {
        if let path = Self.path(of: file, in: folder) {
            imports.claim(SharedImports.Claimed(id: .make(.file, in: root.zone), root: root, workspace: workspace, path: path))
        }
    }

    func settle(_ file: URL) {
        if let path = Self.path(of: file, in: folder) {
            imports.settle(path, in: workspace)
        }
        taken()
    }

    /// `file`'s path in `folder`, when it's inside it. Its own folder is resolved rather than itself, which resolves no
    /// link (`/var`) while it isn't written yet.
    static func path(of file: URL, in folder: URL) -> String? {
        let file = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.pathComponents + [file.lastPathComponent]
        let folder = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard file.count > folder.count, Array(file.prefix(folder.count)) == folder else {
            return nil
        }
        return file.dropFirst(folder.count).joined(separator: "/")
    }
}
