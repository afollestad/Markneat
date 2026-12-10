import Foundation

/// Shared notes as they arrive. An owner's records are untrusted: only files are taken, each in a share rooted at a note
/// (a medium whose `parent` is itself in a share is ignored), and only at paths at or below its note's folder.
extension SharedNotesSync {
    func apply(_ fetched: SyncFetchedZone) {
        defer { held.discardStaged(fetched.changed) }
        guard let store, case .shared = fetched.zone else {
            return
        }
        for record in fetched.changed {
            newer[record.id] = record.schemaVersion > SyncBaseStore.version ? heldRoot(of: record) : nil
        }
        if !newer.isEmpty {
            // Fetched again whole once this Mac runs a version that reads them (`open`).
            store.update { $0.deferredAt = SyncBaseStore.version }
        }
        // A version agreed here already, as a whole fetch brings again, would set a change made here aside for nothing.
        let records = fetched.changed.filter { record in
            let agreed = record.changeTag != nil && store.base(record.id)?.changeTag == record.changeTag && store.entry(record.id) != nil
            return record.type.belongs(in: fetched.zone) && record.schemaVersion <= SyncBaseStore.version && !agreed
        }
        var deleted = Set(fetched.deleted)
        if fetched.isWhole {
            let present = Set(fetched.changed.map(\.id))
            deleted.formUnion(store.baseIDs(in: fetched.zone).filter { !present.contains($0) })
            let skipped = Array(held.records.keys) + newer.keys
            deleted.formUnion(skipped.filter { $0.zone == fetched.zone && !present.contains($0) })
        }
        // Never applied, so nothing else drops them, and no later fetch says so again.
        for id in deleted {
            held.drop(id)
            newer[id] = nil
        }
        var touched: Set<WorkspaceID> = []
        // Notes first: a note's loss takes its media with it.
        for id in deleted.sorted() where store.base(id)?.shareName != nil {
            touched.formUnion(detach(id))
        }
        for id in deleted.sorted() where store.base(id) != nil {
            touched.formUnion(removeMedium(id))
        }
        var shares: [String: [SyncRecord]] = [:]
        for record in records {
            if let root = record.shareName != nil ? record.id.name : record.parent {
                shares[root, default: []].append(record)
            }
        }
        for (root, records) in shares.sorted(by: { $0.key < $1.key }) {
            touched.formUnion(applyShare(SyncRecordID(zone: fetched.zone, name: root), records))
        }
        claimsChanged(in: touched)
    }

    /// Ends a fetch: one whole tells which zones are gone, and makes what's claimed known again.
    func finishFetching(wasWhole: Bool) {
        guard let store else {
            return
        }
        var touched: Set<WorkspaceID> = []
        if wasWhole {
            for zone in store.syncedZones.subtracting(deliveredZones).sorted(by: { $0.storageKey < $1.storageKey }) {
                touched.formUnion(lose(zone))
            }
            let refetchAsked = refetchAsked
            store.update { $0.needsRefetch = refetchAsked }
            refetchFellShort = refetchAsked
            // One that fell short, as of a zone it left unapplied, may have left a file this Mac wrote unclaimed.
            if store.state.recordsLost, !lossAwaitsHeld, !refetchAsked {
                lossAwaitsHeld = true
                // Claims are known now in each workspace no held record may have a file in.
                touched.formUnion(sync.registry.workspaces.map(\.id))
            }
        }
        deliveredZones = []
        claimsChanged(in: touched)
        settleLoss()
        store.save()
    }

    /// The workspaces where a record held back since records were lost, or skipped as from a newer Markneat, may have a
    /// file this Mac wrote before, which stays unclaimed until it applies: where its note is placed, by this Mac or
    /// another of the account's.
    func workspacesAwaitingHeld() -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let waiting = held.records.values.map { ($0.id, heldRoot(of: $0)) } + newer.map { ($0.key, $0.value) }
        return Set(waiting.compactMap { id, root in
            store.entry(id) == nil ? (placed(root) ?? sync.placement(of: root))?.workspace : nil
        })
    }

    /// Ends the loss of records once nothing held back since may have a file unclaimed (`workspacesAwaitingHeld`).
    func settleLoss() {
        guard let store, lossAwaitsHeld, workspacesAwaitingHeld().isEmpty else {
            return
        }
        lossAwaitsHeld = false
        store.update { $0.recordsLost = false }
        // Each compare meanwhile recorded nothing new.
        claimsChanged(in: Set(sync.registry.workspaces.map(\.id)))
    }

    /// Every share in `zone` ends, as when the zone left the shared database; the workspaces whose claims changed.
    func lose(_ zone: SyncZone) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        var touched: Set<WorkspaceID> = []
        for id in store.baseIDs(in: zone).sorted() where store.base(id)?.shareName != nil {
            touched.formUnion(detach(id))
        }
        store.forget(zone)
        held.drop(in: zone)
        newer = newer.filter { $0.key.zone != zone }
        return touched
    }

    func claimsChanged(in workspaces: Set<WorkspaceID>) {
        for workspace in workspaces.sorted(by: { $0.rawValue < $1.rawValue }) {
            sync.claimsChanged(in: workspace)
        }
    }

    /// Lets go of the note `root`'s share, keeping its files here as the person's own.
    private func detach(_ root: SyncRecordID) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let workspace = placed(root)?.workspace
        for id in store.baseIDs(in: root.zone) where id == root || store.base(id)?.parent == root.name {
            store.setEntry(id, nil)
            store.removeBase(id)
        }
        for (id, record) in held.records where id == root || id.zone == root.zone && record.parent == root.name {
            held.drop(id)
        }
        newer = newer.filter { $0.value != root }
        setPlaced(nil, of: root)
        // Shared again, it goes where the person then chooses.
        if sync.placement(of: root) != nil {
            sync.setPlacement(nil, of: root)
        }
        return workspace.map { [$0] } ?? []
    }

    /// A medium that left its note's share: to the Trash unless it changed here, which keeps it as the person's own.
    private func removeMedium(_ id: SyncRecordID) -> Set<WorkspaceID> {
        guard let store, let base = store.base(id) else {
            return []
        }
        let placement = root(of: id).flatMap(placed)
        held.drop(id)
        if let entry = store.entry(id), let placement, let folder = sync.registry.intactDirectory(for: placement.workspace) {
            _ = sync.files(store, in: folder).trashUnchanged(id, entry: entry, agreed: .init(path: entry.path, digest: base.digest)) {
                self.sync.host?.hasUnsavedEdits(at: $0) == true
            }
        }
        store.setEntry(id, nil)
        store.removeBase(id)
        return placement.map { [$0.workspace] } ?? []
    }

    /// Applies one share's records, its note's first; the workspace whose claims changed, if any did.
    private func applyShare(_ root: SyncRecordID, _ records: [SyncRecord]) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let note = records.first { $0.id == root }
        let base = store.base(root)
        // Records naming a medium as their parent.
        if note.map({ $0.shareName == nil }) ?? (base.map { $0.shareName == nil } ?? false) {
            return []
        }
        guard let notePath = note.flatMap(Self.path) ?? base?.path else {
            // A medium before its note, which may yet arrive.
            if base == nil {
                records.forEach { held.hold($0) }
            }
            return []
        }
        guard let (placement, folder) = place(root, notePath: notePath, records: records) else {
            records.forEach { held.hold($0) }
            return []
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let files = sync.files(store, in: folder)
        var applied = false
        for record in records.sorted(by: { ($0.id == root ? 0 : 1, $0.id) < ($1.id == root ? 0 : 1, $1.id) }) {
            guard let path = Self.path(of: record), let relative = Self.relative(path, to: noteFolder) else {
                continue
            }
            let local = placement.folder.isEmpty ? relative : placement.folder + "/" + relative
            applied = applyFile(record, ownerPath: path, at: local, in: placement.workspace, files: files) || applied
        }
        return applied ? [placement.workspace] : []
    }

    /// Where `root`'s files go, and its workspace's folder; `nil` until known. A new note goes where another of the
    /// account's Macs put it, else where the person chose, else in Notes (only `mayPlace`), in a folder named after
    /// itself should any of its files land on something there.
    private func place(_ root: SyncRecordID, notePath: String, records: [SyncRecord]) -> (SharePlacement, URL)? {
        if let placement = placed(root) {
            return sync.registry.intactDirectory(for: placement.workspace).map { (placement, $0) }
        }
        if let agreed = sync.placement(of: root) {
            guard sync.isSyncable(agreed.workspace), let folder = sync.registry.intactDirectory(for: agreed.workspace) else {
                return nil
            }
            setPlaced(agreed, of: root)
            return (agreed, folder)
        }
        guard mayPlace, sync.store?.state.wholeFetchApplied == true else {
            return nil
        }
        let workspace = chosen[root].flatMap { sync.isSyncable($0) ? $0 : nil } ?? .notes
        guard sync.isSyncable(workspace), let folder = sync.registry.intactDirectory(for: workspace) else {
            return nil
        }
        var placement = SharePlacement(workspace: workspace, folder: "")
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let waiting = held.records.values.filter { heldRoot(of: $0) == root }
        let paths = (records + waiting).compactMap { Self.path(of: $0).flatMap { Self.relative($0, to: noteFolder) } }
        if paths.contains(where: { lands($0, in: folder, workspace: workspace) }) {
            let stem = ((notePath as NSString).lastPathComponent as NSString).deletingPathExtension
            placement = SharePlacement(workspace: workspace, folder: FileNames.unique(stem: stem, pathExtension: "", in: folder).lastPathComponent)
        }
        chosen[root] = nil
        setPlaced(placement, of: root)
        sync.setPlacement(placement, of: root)
        return (placement, folder)
    }

    /// Whether a file at `path` would land on an item there, or on a claimed file, or need a folder where a file is.
    private func lands(_ path: String, in folder: URL, workspace: WorkspaceID) -> Bool {
        let claimed = Set(entries(in: workspace).values.map { $0.path.lowercased() })
        let parts = path.split(separator: "/").map(String.init)
        return parts.indices.contains { index in
            let prefix = parts[...index].joined(separator: "/")
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent(prefix).path, isDirectory: &isFolder)
            return index == parts.count - 1 ? exists || claimed.contains(prefix.lowercased()) : exists && !isFolder.boolValue
        }
    }

    /// Writes one record's file at `path`, or where it is here when only it moved here; whether what's claimed changed.
    /// Held while it's open with unsaved edits, or a write fails.
    private func applyFile(_ record: SyncRecord, ownerPath: String, at path: String, in workspace: WorkspaceID, files: SyncFileWriter) -> Bool {
        guard let store else {
            return false
        }
        let id = record.id
        let entry = store.entry(id)
        let open = [entry?.path, path].compactMap(\.self).map { files.root.appendingPathComponent($0) }
        if open.contains(where: { sync.host?.hasUnsavedEdits(at: $0) == true }) {
            SyncLog.logger.info("Held a shared file's change until its unsaved edits are saved")
            held.hold(record)
            return false
        }
        guard let content = record.content, let incoming = content.data() else {
            held.drop(id)
            requestRefetch()
            return false
        }
        let arrival = Arrival(id: id, incoming: incoming, digest: SyncDigest.of(incoming), path: path, workspace: workspace, files: files)
        let written = if let entry, let local = files.currentDigest(of: entry, id: id) {
            applyOverLocal(arrival, entry: entry, local: local, moves: ownerPath != store.base(id)?.path)
        } else {
            placeNew(arrival)
        }
        guard written else {
            held.hold(record)
            // A move before the write that failed changed what's claimed all the same.
            return store.entry(id) != entry
        }
        held.drop(id, keeping: content)
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
        store.setBase(id, SyncBaseStore.Base(path: ownerPath, digest: arrival.digest).agreeing(with: record))
        store.setBaseContent(SyncFileReader.mergeableText(incoming), for: id)
        return true
    }

    /// One record's file arriving, and where it goes.
    private struct Arrival {
        let id: SyncRecordID
        let incoming: Data
        let digest: String
        let path: String
        let workspace: WorkspaceID
        let files: SyncFileWriter
    }

    /// The file is here: moved to the arrival's path when its owner moved it (`moves`), so a move here stays otherwise,
    /// then theirs, with a change made here kept beside it.
    private func applyOverLocal(_ arrival: Arrival, entry: SyncBaseStore.Entry, local: String, moves: Bool) -> Bool {
        let files = arrival.files
        var path = entry.path
        if moves, arrival.path != path {
            guard let moved = files.move(path, to: arrival.path) else {
                return false
            }
            path = moved
            files.setEntry(arrival.id, path: moved)
        }
        guard local != arrival.digest else {
            return true
        }
        if local != files.store.base(arrival.id)?.digest {
            guard keepBeside(path, files: files) else {
                return false
            }
        }
        return files.write(arrival.incoming, at: path, id: arrival.id)
    }

    /// Nothing here holds the record's file. An item at `path` that a sync holds, or a folder, keeps its place, and the
    /// file goes beside it; a file none holds, as this note's own once this Mac lost its records, is taken for it, kept
    /// beside when it differs.
    private func placeNew(_ arrival: Arrival) -> Bool {
        let (id, path, files) = (arrival.id, arrival.path, arrival.files)
        let url = files.root.appendingPathComponent(path)
        guard let occupant = WorkspaceScanner.item(at: url, path: path) else {
            return files.write(arrival.incoming, at: path, id: id)
        }
        let isClaimed = entries(in: arrival.workspace).contains { $0.key != id && $0.value.path.lowercased() == path.lowercased() }
        if occupant.isFolder || isClaimed || sync.holdsItem(at: path, in: arrival.workspace) {
            return files.write(arrival.incoming, at: files.freePath(beside: path), id: id)
        }
        guard let local = SyncDigest.ofFile(url) else {
            return false
        }
        guard local != arrival.digest else {
            files.setEntry(id, path: path, digest: arrival.digest)
            return true
        }
        return keepBeside(path, files: files) && files.write(arrival.incoming, at: path, id: id)
    }

    /// Keeps the file at `path` beside it as a conflict copy from this Mac, unless one an attempt whose write then failed
    /// kept is there already.
    private func keepBeside(_ path: String, files: SyncFileWriter) -> Bool {
        guard let data = try? Data(contentsOf: files.root.appendingPathComponent(path)) else {
            return false
        }
        if files.hasConflictCopy(of: SyncDigest.of(data), beside: path, from: sync.macName) {
            return true
        }
        return files.writeConflictCopy(data, beside: path, from: sync.macName) != nil
    }

    private static func path(of record: SyncRecord) -> String? {
        SyncPayloads.decode(SyncPayloads.File.self, from: record.payload).map(\.path).flatMap { SyncFileWriter.isValidPath($0) ? $0 : nil }
    }

    /// `path` relative to `folder`, or `nil` outside it.
    private static func relative(_ path: String, to folder: String) -> String? {
        guard !folder.isEmpty else {
            return path
        }
        return path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : nil
    }
}
