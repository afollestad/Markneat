import Foundation

/// What sync keeps of the links of the notes an item is or holds, for where it goes (`WorkspaceSync.linksTravelled`).
public struct TravellingLinks: Sendable {
    /// By each note's lowercased path in the item, empty for the item itself.
    let notes: [String: SyncBaseStore.KeptLinks]
}

/// A note moved to another workspace, or copied, gets a record of its own, which nothing ties to the one it had: its links
/// would read as added by the person, and a private file someone else named would join its next share.
extension WorkspaceSync {
    /// What's kept of the notes `item` is or holds, taken before it goes or is copied: a compare drops it after.
    public func linksLeaving(_ item: URL) -> TravellingLinks? {
        guard let (workspace, path) = workspaceItem(at: item), let store = keptStore else {
            return nil
        }
        let zone = SyncZone.workspace(workspace)
        let start = path.lowercased()
        var notes: [String: SyncBaseStore.KeptLinks] = [:]
        let isInItem = { (path: String) in path.lowercased() == start || path.lowercased().hasPrefix(start + "/") }
        let add = { (path: String, links: SyncBaseStore.KeptLinks) in
            guard isInItem(path) else {
                return
            }
            var links = links
            // Where the item lands, any of them may be written anew, and lead to another file.
            (links.hasMoved, links.isUnread) = (true, true)
            notes[String(path.lowercased().dropFirst(start.count).drop { $0 == "/" })] = links
        }
        store.travelled(in: zone).forEach(add)
        for id in store.linkIDs(in: zone) where !store.isOffered(id) {
            if let entry = store.entry(id), let links = store.links(of: id) {
                add(entry.path, links)
            }
        }
        shared?.notesNamingOthers(in: workspace, where: isInItem).forEach { add($0, .init()) }
        return notes.isEmpty ? nil : TravellingLinks(notes: notes)
    }

    /// Has `links`, of an item now at `destination`, hold for its notes there.
    public func linksTravelled(_ links: TravellingLinks, to destination: URL) {
        guard let (workspace, path) = workspaceItem(at: destination), let store = keptStore else {
            return
        }
        let zone = SyncZone.workspace(workspace)
        let landed = links.notes.map { name, links in
            ((name.isEmpty ? path : path + "/" + name).lowercased(), links)
        }
        for id in store.keepTravelled(Dictionary(landed) { first, _ in first }, in: zone) {
            // Read before, its links were taken for the person's.
            sharedMedia[id] = nil
        }
        // Now, or a quit before the next compare forgets it.
        store.save()
        if isSyncable(workspace) {
            // A listing under way may hold the notes already, and is applied without this otherwise (`reconcile`).
            appliedGeneration[zone, default: 0] += 1
            dirtyWorkspaces.insert(workspace)
            scheduleLocalSync()
        }
    }

    /// The account's, or, while sync is off, the last one's, whose shares it finds once back.
    private var keptStore: SyncBaseStore? {
        store ?? lastAccountStore(in: directory)
    }
}

extension WorkspaceSync {
    fileprivate func lastAccountStore(in directory: URL) -> SyncBaseStore? {
        guard let folder = lastAccountFolder(),
              FileManager.default.fileExists(atPath: directory.appendingPathComponent(folder, isDirectory: true).path) else {
            return nil
        }
        let store = SyncBaseStore(directory: directory, folder: folder)
        // Keeps the mark that a damaged one's records are lost (`readReceivedPaths()`).
        store.save()
        return store
    }
}

extension SharedNotesSync {
    /// Where the notes others share here are in `workspace`, but for those that name only files in their share. While sync
    /// isn't connected, any the last account had here. `isInItem`: which paths matter, as each of those notes is read.
    func notesNamingOthers(in workspace: WorkspaceID, where isInItem: (String) -> Bool) -> [String] {
        guard store != nil else {
            return lastNotes(in: workspace)
        }
        guard let folder = sync.registry.intactDirectory(for: workspace) else {
            return []
        }
        return entries(in: workspace).filter { id, entry in
            isNote(entry) && isInItem(entry.path)
                && root(of: id).map { linksOutsideShare(of: id, at: entry.path, in: folder, root: $0)?.isEmpty != true } == true
        }.map(\.value.path)
    }

    private func lastNotes(in workspace: WorkspaceID) -> [String] {
        // Moved since the store was read, only these know where.
        var paths = Array(sync.lastReceivedPaths[workspace] ?? [])
        guard let store = waitingStore ?? sync.lastAccountStore(in: directory) else {
            return paths
        }
        for placed in store.state.placed.values where placed.placement?.workspace == workspace {
            guard let root = placed.rootID else {
                continue
            }
            paths += store.entries(in: root.zone).filter { id, entry in
                isNote(entry) && (id == root || store.base(id)?.parent == root.name)
            }.map(\.value.path)
        }
        return paths
    }

    private func isNote(_ entry: SyncBaseStore.Entry) -> Bool {
        !entry.isFolder && MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: entry.path))
    }
}

extension SyncBaseStore {
    /// `Records.travelled` of `zone`.
    func travelled(in zone: SyncZone) -> [String: KeptLinks] {
        zones[zone]?.travelled ?? [:]
    }

    /// Keeps `links`, by lowercased path, for the notes there, returning those that have a record already.
    func keepTravelled(_ links: [String: KeptLinks], in zone: SyncZone) -> [SyncRecordID] {
        var found: [SyncRecordID] = []
        changeRecords(in: zone) { records in
            records.travelled.merge(links) { _, now in now }
            for (name, entry) in records.entries where !entry.isFolder {
                if let arrived = records.travelled.removeValue(forKey: entry.path.lowercased()) {
                    records.linksTravelled(arrived, to: name)
                    found.append(SyncRecordID(zone: zone, name: name))
                }
            }
        }
        return found
    }

    /// Follows an item renamed or moved before a compare gave it a record.
    func travelledMoved(from old: String, to new: String, in zone: SyncZone) {
        let (old, new) = (old.lowercased(), new.lowercased())
        let moved = travelled(in: zone).filter { $0.key == old || $0.key.hasPrefix(old + "/") }
        guard !moved.isEmpty else {
            return
        }
        changeRecords(in: zone) { records in
            for (path, links) in moved {
                records.travelled[path] = nil
                records.travelled[new + path.dropFirst(old.count)] = links
            }
        }
    }

    /// Seals or drops what's kept in the clear for the notes at `locked`, lowercased paths in `root`, and for any gone, which
    /// may be locked anywhere since.
    func sealTravelled(in zone: SyncZone, root: URL, locked: Set<String>, keys: NoteKeyring) {
        for (path, links) in travelled(in: zone) {
            let note = root.appendingPathComponent(path)
            var links = links
            if locked.contains(path) || !FileManager.default.fileExists(atPath: note.path), links.seal(as: try? Data(contentsOf: note), keys: keys) {
                changeRecords(in: zone) { $0.travelled[path] = links }
            }
        }
    }

    /// `zone`'s folder was compared, holding `items`.
    func compared(in zone: SyncZone, listed items: [ScannedItem]) {
        setFollowedMoves(false, in: zone)
        guard !travelled(in: zone).isEmpty else {
            return
        }
        let listed = Set(items.map { $0.path.lowercased() })
        changeRecords(in: zone) { $0.travelled = $0.travelled.filter { listed.contains($0.key) } }
    }
}
