import Foundation

/// Shared notes as they arrive. An owner's records are untrusted: only files are taken, each in a share rooted at a note
/// (a medium whose `parent` is itself in a share is ignored), and only at paths at or below its note's folder.
extension SharedNotesSync {
    func apply(_ fetched: SyncFetchedZone) {
        defer { held.discardStaged(fetched.changed) }
        guard let store, case .shared = fetched.zone else {
            return
        }
        keepShares(of: fetched)
        for record in fetched.changed {
            newer[record.id] = record.schemaVersion > SyncBaseStore.version ? heldRoot(of: record) : nil
        }
        if !newer.isEmpty {
            // Fetched again whole once this Mac runs a version that reads them (`open`).
            store.update { $0.deferredAt = SyncBaseStore.version }
        }
        for record in fetched.changed {
            reattach(heldRoot(of: record))
        }
        // A version agreed here already, as a whole fetch brings again, would set a change made here aside for nothing.
        let records = fetched.changed.filter { record in
            let agreed = record.changeTag != nil && store.base(record.id)?.changeTag == record.changeTag && store.entry(record.id) != nil
            return record.belongs(in: fetched.zone) && record.schemaVersion <= SyncBaseStore.version && !agreed
                && !isLeavingShare(of: heldRoot(of: record))
        }
        let explicit = Set(fetched.deleted)
        var deleted = explicit
        stopLeaving(where: explicit.contains)
        if fetched.isWhole {
            let present = Set(fetched.changed.map(\.id))
            deleted.formUnion(store.baseIDs(in: fetched.zone).filter { !present.contains($0) && !isNew($0) })
            let skipped = Array(held.records.keys) + newer.keys
            deleted.formUnion(skipped.filter { $0.zone == fetched.zone && !present.contains($0) })
            stopLeaving { $0.zone == fetched.zone && !present.contains($0) }
        }
        // Never applied, so nothing else drops them, and no later fetch says so again.
        for id in deleted {
            held.drop(id)
            newer[id] = nil
        }
        var touched = applyDeletions(deleted, explicit: explicit)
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

    /// Lets go of what's `deleted`, the notes first, since a note's loss takes its media with it and one detached keeps
    /// them: lost when a fetch said so (`explicit`), else detached. The workspaces whose claims changed.
    private func applyDeletions(_ deleted: Set<SyncRecordID>, explicit: Set<SyncRecordID>) -> Set<WorkspaceID> {
        var touched: Set<WorkspaceID> = []
        for id in deleted.sorted() where store?.base(id)?.shareName != nil {
            touched.formUnion(explicit.contains(id) ? loseShare(of: id) : detach(id))
        }
        for id in deleted.sorted() where store?.base(id) != nil && !(root(of: id).map(isDetached) ?? false) {
            touched.formUnion(removeMedium(id))
        }
        return touched
    }

    /// Ends a fetch: one whole tells which zones are gone, and makes what's claimed known again.
    func finishFetching(wasWhole: Bool) {
        guard let store else {
            return
        }
        var touched: Set<WorkspaceID> = []
        if wasWhole {
            // Zones holding only what waits count too, or it would wait on in a zone that's gone.
            let waiting = held.records.keys.map(\.zone) + newer.keys.map(\.zone) + store.state.leaving.values.compactMap { $0.rootID?.zone }
            for zone in store.syncedZones.union(waiting).subtracting(deliveredZones).sorted(by: { $0.storageKey < $1.storageKey }) {
                touched.formUnion(detachShares(in: zone))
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

    func claimsChanged(in workspaces: Set<WorkspaceID>) {
        publishReceivedNotes()
        for workspace in workspaces.sorted(by: { $0.rawValue < $1.rawValue }) {
            sync.claimsChanged(in: workspace)
        }
    }

    /// Applies one share's records, its note's first; the workspace whose claims changed, if any did.
    private func applyShare(_ root: SyncRecordID, _ records: [SyncRecord]) -> Set<WorkspaceID> {
        guard let store else {
            return []
        }
        let isListed = followReplaced(records.map(\.id) + [root], of: root)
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
        guard isListed, let (placement, folder) = place(root, notePath: notePath, records: records) else {
            records.forEach { held.hold($0) }
            return []
        }
        guard var touched = makeRoom(for: root, notePath: notePath, records: records, in: placement.workspace, folder: folder) else {
            records.forEach { held.hold($0) }
            return []
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let agreedFolder = base?.path.map { ($0 as NSString).deletingLastPathComponent }
        // Beside the note as it sits here, which the person may have moved out of the placement's folder.
        let here = store.entry(root).map { ($0.path as NSString).deletingLastPathComponent } ?? placement.folder
        let local = { (path: String, folder: String) in
            Self.relative(path, to: folder).map { here.isEmpty ? $0 : here + "/" + $0 }
        }
        for record in records.sorted(by: { ($0.id == root ? 0 : 1, $0.id) < ($1.id == root ? 0 : 1, $1.id) }) {
            guard let path = Self.path(of: record), let target = local(path, noteFolder) else {
                continue
            }
            // A medium of a note placed in another workspace lands anew in this one.
            if let before = self.root(of: record.id), before != root, placed(before)?.workspace != placement.workspace {
                touched.formUnion(removeMedium(record.id))
            }
            let landing = Landing(path: target, agreed: store.base(record.id)?.path.flatMap { path in agreedFolder.flatMap { local(path, $0) } })
            let files = sync.files(store, in: folder, of: record)
            if applyFile(record, ownerPath: path, at: landing, in: placement.workspace, files: files) {
                touched.insert(placement.workspace)
            }
        }
        return touched
    }

    /// Where `root`'s files go, and its workspace's folder; `nil` until known. A new note goes where another of the
    /// account's Macs put it, else where the person chose, else in Notes (only `mayPlace`), in a folder named after
    /// itself should any of its files land on something there.
    private func place(_ root: SyncRecordID, notePath: String, records: [SyncRecord]) -> (SharePlacement, URL)? {
        if let placement = placed(root) {
            return sync.registry.intactDirectory(for: placement.workspace).map { (placement, $0) }
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let waiting = held.records.values.filter { heldRoot(of: $0) == root }
        let paths = (records + waiting).compactMap { Self.path(of: $0).flatMap { Self.relative($0, to: noteFolder) } }
        if let agreed = sync.placement(of: root) {
            // One kept apart here waits where shared notes go from it (`relocateKeptApart`), here alone, until it syncs again (`follow`).
            let keptApart = sync.store?.state.detached.contains(agreed.workspace) == true
            guard let target = keptApart ? keptApartTarget.map({ SharePlacement(workspace: $0, folder: "") }) : agreed,
                  sync.isSyncable(target.workspace), let folder = sync.registry.intactDirectory(for: target.workspace) else {
                return nil
            }
            // As `follow` puts it.
            let placement = freePlacement(for: root, notePath: notePath, paths: paths, at: target, folder: folder, adopting: adoptsFiles)
            setPlaced(placement, of: root)
            return (placement, folder)
        }
        guard mayPlace, sync.store?.state.wholeFetchApplied == true else {
            return nil
        }
        let workspace = chosen[root].flatMap { sync.isSyncable($0) ? $0 : nil } ?? .notes
        guard sync.isSyncable(workspace), let folder = sync.registry.intactDirectory(for: workspace) else {
            return nil
        }
        let top = SharePlacement(workspace: workspace, folder: "")
        let placement = freePlacement(for: root, notePath: notePath, paths: paths, at: top, folder: folder)
        chosen[root] = nil
        setPlaced(placement, of: root)
        sync.setPlacement(placement, of: root)
        return (placement, folder)
    }

    /// Moves `root`, placed here already, into a folder named after its note, here alone, should a file of `records` new
    /// here or moved by its owner land on something beside it, as `place` would; the workspaces whose claims changed, or
    /// `nil` while one of its files that would move is open with unsaved edits.
    private func makeRoom(
        for root: SyncRecordID, notePath: String, records: [SyncRecord], in workspace: WorkspaceID, folder: URL
    ) -> Set<WorkspaceID>? {
        guard let store, let entry = store.entry(root) else {
            return []
        }
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        let arriving = records.filter { store.entry($0.id) == nil || Self.path(of: $0) != store.base($0.id)?.path }
        let paths = arriving.compactMap { Self.path(of: $0).flatMap { Self.relative($0, to: noteFolder) } }
        let here = SharePlacement(workspace: workspace, folder: (entry.path as NSString).deletingLastPathComponent)
        let placement = freePlacement(for: root, notePath: notePath, paths: paths, at: here, folder: folder, adopting: adoptsFiles)
        guard placement != here else {
            return []
        }
        // Its session would still name where it was as the write that follows checks it (`applyFile`).
        let moving = members(of: root).compactMap { store.entry($0)?.path }
        guard !moving.contains(where: { sync.host?.hasUnsavedEdits(at: folder.appendingPathComponent($0)) == true }) else {
            SyncLog.logger.info("Held a shared note's move until its unsaved edits are saved")
            return nil
        }
        return relocate(root, to: placement)
    }

    /// `placement`, or a folder in it named after the note at `notePath` should any of `root`'s files, at `paths`
    /// relative to the note's folder (else as recorded), land on something there, `adopting` one no sync holds; `folder`
    /// is its workspace's.
    func freePlacement(
        for root: SyncRecordID, notePath: String, paths: [String]? = nil, at placement: SharePlacement, folder: URL, adopting: Bool = false
    ) -> SharePlacement {
        var (placement, paths) = (placement, paths ?? relativePaths(of: root, into: placement.workspace).values.sorted())
        // Out of a folder that's a link here, in which sync lists nothing, with every file of the note's.
        while SyncFileWriter.isPastLink((placement.folder as NSString).appendingPathComponent("note"), in: folder) {
            placement = SharePlacement(workspace: placement.workspace, folder: (placement.folder as NSString).deletingLastPathComponent)
            paths += relativePaths(of: root, into: placement.workspace).values
        }
        let inside = { [placement] (path: String) in placement.folder.isEmpty ? path : placement.folder + "/" + path }
        let lands = { [placement] (path: String) in
            self.lands(inside(path), in: folder, workspace: placement.workspace, except: root, adopting: adopting)
        }
        guard paths.contains(where: lands) else {
            return placement
        }
        let stem = Self.folderStem(for: notePath)
        // The folder made for it there already, which its files hold, unless the person put something in it where one goes.
        if let placed = placed(root), placed.workspace == placement.workspace, !placed.folder.isEmpty,
           (placed.folder as NSString).deletingLastPathComponent == placement.folder,
           FileNames.isVariant((placed.folder as NSString).lastPathComponent, of: stem),
           !(paths + relativePaths(of: root).values).contains(where: {
               self.lands(placed.folder + "/" + $0, in: folder, workspace: placed.workspace, except: root, adopting: adopting)
           }) {
            return placed
        }
        let parent = placement.folder.isEmpty ? folder : folder.appendingPathComponent(placement.folder, isDirectory: true)
        return SharePlacement(
            workspace: placement.workspace, folder: inside(FileNames.unique(stem: stem, pathExtension: "", in: parent).lastPathComponent)
        )
    }

    /// Whether a file at `path` would land on an item there, but for a file no sync holds when `adopting`, or on a
    /// claimed file, or need a folder where a file is; `root`'s own files, which go, aren't in the way.
    private func lands(_ path: String, in folder: URL, workspace: WorkspaceID, except root: SyncRecordID, adopting: Bool) -> Bool {
        let entries = entries(in: workspace)
        let own = Set(entries.filter { self.root(of: $0.key) == root }.values.map { $0.path.lowercased() })
        let claimed = Set(entries.values.map { $0.path.lowercased() }).subtracting(own)
        let parts = path.split(separator: "/").map(String.init)
        for index in parts.indices {
            guard let prefix = SyncFileWriter.onDisk(parts[...index].joined(separator: "/"), in: folder) else {
                return true
            }
            let url = folder.appendingPathComponent(prefix)
            // A link leading nowhere holds its name too.
            guard FileNames.exists(url) else {
                // Nothing's under what isn't there; asked of each part of a deep path, that would take seconds.
                return claimed.contains(([prefix] + parts[(index + 1)...]).joined(separator: "/").lowercased())
            }
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            let exists = !own.contains(prefix.lowercased())
            if index == parts.count - 1 {
                let adopted = adopting && !isFolder.boolValue && !sync.holdsItem(at: prefix, in: workspace)
                return exists && !adopted || claimed.contains(prefix.lowercased())
            }
            if exists, !isFolder.boolValue {
                return true
            }
        }
        return false
    }

    /// Writes one record's file at `landing`, or where it is here when only it moved here; whether what's claimed changed.
    /// Held while it's open with unsaved edits, or a write fails.
    private func applyFile(_ record: SyncRecord, ownerPath: String, at landing: Landing, in workspace: WorkspaceID, files: SyncFileWriter) -> Bool {
        let path = landing.path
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
        let digest = SyncDigest.of(incoming)
        let sent = refused.contains(id) ? [] : (unconfirmed[id] ?? []).filter { $0.digest == digest }
        let arrival = Arrival(
            id: id, incoming: incoming, digest: digest, ours: !sent.isEmpty, sentName: sent.last { $0.path == ownerPath }?.name, path: path,
            agreedPath: landing.agreed, workspace: workspace, files: files
        )
        // Another file at its place (`followReplaced`), or one past a link put there for its folder, never merges with it.
        let isAnother = entry.map { sync.isReplaced($0, of: id, in: workspace) || SyncFileWriter.isPastLink($0.path, in: files.root) }
        let local = isAnother == false ? entry.flatMap { files.currentDigest(of: $0, id: id) } : nil
        let written = if let entry, let local {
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
        failedSends[id] = nil
        unconfirmed[id] = nil
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
        var base = WorkspaceSync.agreedBase(of: record)
        base.path = ownerPath
        base.digest = arrival.digest
        base.name = local.flatMap { _ in arrival.sentName } ?? placedName(of: id, before: entry, theirs: (ownerPath as NSString).lastPathComponent)
        store.noteEdit(record, digest: arrival.digest, before: store.base(id), skew: sync.clockSkew)
        store.setBase(id, base.agreeing(with: record))
        store.setBaseContent(SyncFileReader.mergeableText(incoming), for: id)
        return true
    }

    /// What `Base.name` becomes: the one before while a rename made here stays owed (`ownerPath`).
    private func placedName(of id: SyncRecordID, before entry: SyncBaseStore.Entry?, theirs: String) -> String? {
        let name = { (entry: SyncBaseStore.Entry?) in entry.map { ($0.path as NSString).lastPathComponent } }
        let now = name(store?.entry(id))
        guard let placed = store?.base(id)?.name, let before = name(entry), before != placed, now == before, now != theirs else {
            return now
        }
        return placed
    }

    /// Where a record's file goes here, and where its agreed version did.
    private struct Landing {
        let path: String
        let agreed: String?
    }

    /// One record's file arriving, and where it goes.
    private struct Arrival {
        let id: SyncRecordID
        let incoming: Data
        let digest: String
        /// Its content is a save from here whose result never came, which what's here is as new as or newer than.
        let ours: Bool
        /// The name here that save had, when it holds the path too: what's here then isn't moved, and a later rename goes out.
        let sentName: String?
        let path: String
        let agreedPath: String?
        let workspace: WorkspaceID
        let files: SyncFileWriter
    }

    /// The file is here: moved to the arrival's path when its owner moved it (`moves`), so a move here stays otherwise,
    /// then theirs, merged by lines with a change made here, or with that change kept beside it when they can't merge or
    /// the share refused it (`refuse`).
    private func applyOverLocal(_ arrival: Arrival, entry: SyncBaseStore.Entry, local: String, moves: Bool) -> Bool {
        let files = arrival.files
        var path = entry.path
        if arrival.sentName == nil, let target = target(of: arrival, at: path, moves: moves), target != path {
            guard let moved = files.move(path, to: target) else {
                return false
            }
            removeEmptiedFolders(above: [path], in: files.root, workspace: arrival.workspace)
            path = moved
            files.setEntry(arrival.id, path: moved)
        }
        let agreed = files.store.base(arrival.id)?.digest
        let written: Bool
        if local == arrival.digest {
            written = true
        } else if refused.contains(arrival.id) {
            let name = (path as NSString).lastPathComponent
            let kept = keepBeside(path, of: arrival, label: "Your Changes") { copy in
                "You can only view “\(name)” now, so your changes to it were saved as “\((copy as NSString).lastPathComponent)”."
            }
            written = kept && files.write(arrival.incoming, at: path, id: arrival.id)
        } else if arrival.digest == agreed || arrival.ours {
            // Only the copy here changed: it goes out.
            written = true
        } else if local == agreed {
            written = files.write(arrival.incoming, at: path, id: arrival.id)
        } else if let merged = merged(arrival, at: path) {
            written = files.write(merged, at: path, id: arrival.id)
        } else {
            written = keepBeside(path, of: arrival, label: SyncFileWriter.conflictLabel(from: sync.deviceName))
                && files.write(arrival.incoming, at: path, id: arrival.id)
        }
        if written {
            refused.remove(arrival.id)
        }
        return written
    }

    /// Where the file at `path` goes, if it moves: renamed as its owner renamed it, unless the person renamed it here
    /// and the owner didn't, and into another folder only as the owner's move changed where it lands here, so a move here
    /// stays; or back to the owner's name once the share refused the person's.
    private func target(of arrival: Arrival, at path: String, moves: Bool) -> String? {
        let base = arrival.files.store.base(arrival.id)
        let name = (path as NSString).lastPathComponent
        let theirs = (arrival.path as NSString).lastPathComponent
        let renamedHere = base?.name.map { $0 != name } ?? false
        let sibling = { (path: String, name: String) in
            let folder = (path as NSString).deletingLastPathComponent
            return folder.isEmpty ? name : folder + "/" + name
        }
        if refused.contains(arrival.id), renamedHere {
            return sibling(path, theirs)
        }
        guard moves else {
            return nil
        }
        let renamedThere = theirs != base?.path.map { ($0 as NSString).lastPathComponent }
        let folder = { (path: String?) in path.map { ($0 as NSString).deletingLastPathComponent } }
        let movedThere = folder(arrival.agreedPath).map { $0 != folder(arrival.path) } ?? true
        return sibling(movedThere ? arrival.path : path, renamedHere && !renamedThere ? name : theirs)
    }

    /// Theirs merged by lines over the agreed text with the copy here; `nil` when either isn't text a merge takes, no text
    /// was agreed, or the edits overlap.
    private func merged(_ arrival: Arrival, at path: String) -> Data? {
        let text = { (data: Data?) in SyncFileReader.mergeableText(data).flatMap { String(bytes: $0, encoding: .utf8) } }
        guard let base = text(arrival.files.store.baseContent(arrival.id)),
              let ours = text(try? Data(contentsOf: arrival.files.root.appendingPathComponent(path))), let theirs = text(arrival.incoming),
              let merged = LineMerge.merge(base: base, ours: ours, theirs: theirs) else {
            return nil
        }
        return Data(merged.utf8)
    }

    /// Whether a file no sync holds may be a shared one this Mac wrote, its records since lost. Any other is the person's
    /// own, which would go to the people of the share once taken for theirs.
    private var adoptsFiles: Bool {
        store?.state.recordsLost == true
    }

    /// Nothing here holds the record's file. An item at `path` keeps its place, and the file goes beside it, unless it may
    /// be this file (`adoptsFiles`) and holds the same: one that differs may be the person's own.
    private func placeNew(_ arrival: Arrival) -> Bool {
        let (id, path, files) = (arrival.id, arrival.path, arrival.files)
        let url = files.root.appendingPathComponent(path)
        guard FileNames.exists(url) else {
            return files.write(arrival.incoming, at: path, id: id)
        }
        let held = files.onDisk(path)
        let isClaimed = entries(in: arrival.workspace).contains { $0.key != id && $0.value.path.lowercased() == held.lowercased() }
        guard adoptsFiles, WorkspaceScanner.item(at: url, path: path)?.isFolder == false, !isClaimed,
              !sync.holdsItem(at: held, in: arrival.workspace), SyncDigest.ofFile(url) == arrival.digest else {
            return files.write(arrival.incoming, at: files.freePath(beside: path), id: id)
        }
        files.setEntry(id, path: path, digest: arrival.digest)
        return true
    }

    /// Keeps the file at `path` beside it as "Name (label)", unless one an attempt whose write then failed kept is there
    /// already; a copy made tells the person its `notice`.
    private func keepBeside(_ path: String, of arrival: Arrival, label: String, notice: ((String) -> String)? = nil) -> Bool {
        guard let data = try? Data(contentsOf: arrival.files.root.appendingPathComponent(path)) else {
            return false
        }
        if arrival.files.hasCopy(of: SyncDigest.of(data), beside: path, labeled: label) {
            return true
        }
        noteCopy(data, of: arrival.id, at: path, in: arrival.workspace, folder: arrival.files.root)
        guard let copy = arrival.files.writeCopy(data, beside: path, labeled: label) else {
            return false
        }
        notice.map { sync.report($0(copy)) }
        return true
    }

    private static func path(of record: SyncRecord) -> String? {
        SyncPayloads.decode(SyncPayloads.File.self, from: record.payload).map(\.path).flatMap { SyncFileWriter.isValidPath($0) ? $0 : nil }
    }

    /// `path` relative to `folder`, or `nil` outside it.
    static func relative(_ path: String, to folder: String) -> String? {
        guard !folder.isEmpty else {
            return path
        }
        return path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : nil
    }
}
