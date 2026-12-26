import Foundation

/// Another Mac's changes as they arrive: each zone applied once its fetch completes, into the workspace's folder
/// (`SyncFileWriter`), a file this Mac changed too as `SyncFileMerge.resolve` decides.
extension WorkspaceSync {
    func apply(_ fetched: SyncFetchedZone) {
        defer { held.discardStaged(fetched.changed) }
        guard store != nil else {
            return
        }
        appliedGeneration[fetched.zone, default: 0] += 1
        switch fetched.zone {
        case .library:
            applyLibrary(fetched)
        case .workspace(let id):
            applyWorkspace(fetched, id)
        case .shared:
            // Never delivered: this sync's transport reads only the private database.
            break
        }
        publishPins()
    }

    private func applyWorkspace(_ fetched: SyncFetchedZone, _ id: WorkspaceID) {
        guard let store, takesChanges(in: fetched, for: id) else {
            return
        }
        let records = fetched.changed.filter { $0.type.belongs(in: fetched.zone) }
        if records.contains(where: { $0.schemaVersion > SyncBaseStore.version }) {
            store.update { state in
                state.deferred.insert(id)
                state.deferredAt = SyncBaseStore.version
            }
            transport.cancelPending(in: fetched.zone)
            let name = registry.workspace(id)?.name ?? "A workspace"
            report("“\(name)” has changes from a newer Markneat, so it doesn't sync until this one is updated.")
            return
        }
        guard adoptIfNew(id, from: records) else {
            return
        }
        if isMadeAgain(fetched, records: records) {
            // A whole fetch that brings the zone's record merges now. One without found the zone not yet filled, as while
            // another Mac saves its records, and another now would find the same, so it fell short; anything else asks for one.
            let mergesNow = fetched.isWhole && records.contains { $0.id == .workspace(id) }
            let when = mergesNow ? "" : " once fetched whole"
            SyncLog.logger.notice("A workspace's zone was made again; merging with it by content\(when, privacy: .public)")
            forgetToMerge(id, refetching: !fetched.isWhole)
            if fetched.isWhole, !mergesNow {
                refetchAfterFailure()
            }
            guard mergesNow else {
                return
            }
        }
        guard syncRoot(of: id) != nil else {
            holdAway(id)
            return
        }
        // A version this Mac already agreed on, as its own save coming back, holds nothing new; applied, it could undo
        // what moved since, such as a folder's move that carried its files' agreed paths along (`moveEntries`).
        let changed = records.filter { record in
            guard let agreed = store.base(record.id)?.changeTag, agreed == record.changeTag else {
                return true
            }
            skipAgreed(record)
            return false
        }
        if let record = changed.first(where: { $0.type == .workspace }) {
            applyName(record, id)
        }
        // Where a new name moved it.
        guard let root = registry.intactDirectory(for: id) else {
            holdAway(id)
            return
        }
        heldAway.remove(id)
        applyItems(changed, of: fetched, present: Set(records.map(\.id)), root: root)
    }

    /// Applies a zone's deletions of files, then its folders and files, over what moved here since the last compare
    /// (`followMovesSinceCompare`): files deleted go before folders and files arriving, which may take their paths, and
    /// folders deleted go last, once emptied, with any record a folder claimed let go of (`claimFolder`).
    private func applyItems(_ changed: [SyncRecord], of fetched: SyncFetchedZone, present: Set<SyncRecordID>, root: URL) {
        guard let store else {
            return
        }
        // Items are placed by the zone's folders (`placement`) when one is new here or a folder moved here, so only then
        // are they worked out, and again only once something here moved since.
        let placesNew = changed.contains { ($0.type == .file || $0.type == .folder) && store.entry($0.id) == nil }
        let needsPlaces = { placesNew || self.queuesFolderChange(in: fetched.zone) }
        var places = needsPlaces() ? folderPlaces(in: fetched.zone) : .none
        let listed = followMovesSinceCompare(
            changed, deletions: deletions(in: fetched, present: present), in: fetched.zone, root: root, moved: places.moved + places.earlier
        )
        if listed, needsPlaces() {
            places = folderPlaces(in: fetched.zone)
        }
        let folders = changed.filter { $0.type == .folder }.compactMap { record in
            SyncPayloads.decode(SyncPayloads.Folder.self, from: record.payload).map { (record, $0) }
        }
        let arriving = Set(folders.map { $0.1.path.lowercased() })
        // Files deleted go first, leaving their places to folders, as one another Mac replaced with a folder of its name;
        // so do files moving away from where a folder arrives, which would otherwise go beside it (`besideAFile`), and it
        // beside them in turn on the other Mac.
        let deleted = deletions(in: fetched, present: present).filter { store.entry($0)?.isFolder != true }
        filesDeleted(deleted, arriving: changed)
        deleted.forEach { applyDeletion($0, root: root) }
        let files = changed.filter { $0.type == .file }
        let leaving = filesLeaving(files, from: arriving)
        for record in movingAwayFirst(files.filter { leaving.contains($0.id) }) {
            applyFile(record, root: root, folders: places)
        }
        applyFolders(folders, in: fetched.zone, root: root, places: &places, needsPlaces: needsPlaces)
        // Files here before new ones, so one moving away leaves its place to one made there since.
        let rest = files.filter { !leaving.contains($0.id) }
        if !folders.isEmpty, !rest.isEmpty, needsPlaces() {
            places = folderPlaces(in: fetched.zone)
        }
        for record in movingAwayFirst(rest.filter { store.entry($0.id) != nil }) + rest.filter({ store.entry($0.id) == nil }) {
            applyFile(record, root: root, folders: places)
        }
        for id in deletions(in: fetched, present: present) where store.entry(id)?.isFolder == true || store.base(id) != nil {
            applyDeletion(id, root: root)
        }
    }

    /// Applies a fetch's folders. Folders here go before new ones, so a folder moving away, at any depth, leaves its place
    /// to one made there since (a move into a folder not made yet makes it), and new ones go into folders moved here as
    /// those left them; `places` follows each that changes them.
    private func applyFolders(
        _ folders: [(SyncRecord, SyncPayloads.Folder)],
        in zone: SyncZone,
        root: URL,
        places: inout FolderPlaces,
        needsPlaces: () -> Bool
    ) {
        guard let store else {
            return
        }
        let byDepth = folders.sorted { Self.depth($0.1.path) < Self.depth($1.1.path) }
        let new = byDepth.filter { store.entry($0.0.id) == nil }
        let payloads = Dictionary(folders.map { ($0.0.id, $0.1) }) { first, _ in first }
        let arriving = Set(folders.map { $0.1.path.lowercased() })
        for record in movingAwayFirst(byDepth.map(\.0).filter { store.entry($0.id) != nil }) {
            let changed = applyFolder(record, payloads[record.id] ?? .init(path: ""), root: root, folders: places, arriving: arriving)
            if changed, needsPlaces() {
                places = folderPlaces(in: zone)
            }
        }
        for (record, payload) in new {
            applyFolder(record, payload, root: root, folders: places, arriving: arriving)
            // Named apart from the version, as beside a file holding its name, it takes what arrives in it.
            if let entry = store.entry(record.id), (entry.path as NSString).lastPathComponent != (payload.path as NSString).lastPathComponent {
                places = folderPlaces(in: zone)
            }
        }
    }

    /// The files here that `files`, another Mac's versions, move away from where a folder arrives (`arriving`, lowercased);
    /// not into that folder, as one put in a folder then given its name, which can't be made while the file holds its place:
    /// the folder goes beside it, and the file follows.
    private func filesLeaving(_ files: [SyncRecord], from arriving: Set<String>) -> Set<SyncRecordID> {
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

    /// Whether the workspace takes another Mac's changes now: it syncs here, and isn't kept apart, on its way out, asked
    /// about, or held back. Ones skipped while it's deleted or asked about are noted, to fetch again should the deletion be
    /// withdrawn.
    private func takesChanges(in fetched: SyncFetchedZone, for id: WorkspaceID) -> Bool {
        guard let store, syncsWorkspaces else {
            return false
        }
        let state = store.state
        let takes = !removing.contains(id) && !state.detached.contains(id) && !state.outgoingTombstones.contains(id)
            && !state.outgoingZoneDeletions.contains(id) && !state.awaitingConfirmation.contains(id) && !state.deferred.contains(id)
        // One kept apart takes nothing until Sync Again, which fetches everything anyway.
        if !takes, !state.detached.contains(id), state.awaitingConfirmation.contains(id) || state.tombstones.contains(id),
           !fetched.changed.isEmpty {
            store.update { $0.skipped.insert(id) }
        }
        return takes
    }

    /// Adds a workspace another Mac made, named by its record; `false` when there's none to apply to: one deleted here
    /// while sync wasn't looking has bases, and its tombstone goes out (`reconcileEverything`); and one deleted for good
    /// waits for any withdrawal of that.
    private func adoptIfNew(_ id: WorkspaceID, from records: [SyncRecord]) -> Bool {
        guard let store, registry.workspace(id) == nil else {
            return true
        }
        guard !store.hasBases(in: .workspace(id)) else {
            return false
        }
        // Deleted, and gone from here: it comes back only with the deletion's withdrawal, whole (`tombstoneWithdrawn`).
        guard !store.state.tombstones.contains(id) else {
            if !records.isEmpty {
                store.update { $0.skipped.insert(id) }
            }
            return false
        }
        guard let record = records.first(where: { $0.type == .workspace }),
              let payload = SyncPayloads.decode(SyncPayloads.Workspace.self, from: record.payload) else {
            if !records.isEmpty {
                refetchAfterFailure()
            }
            return false
        }
        guard let adopted = try? registry.adoptSynced(id, name: payload.name) else {
            report("Markneat couldn't make a folder for “\(payload.name)” from another device.")
            return false
        }
        // A new folder: nothing in it has a history here, whatever this Mac kept of one it trashed.
        store.dropHistory(in: .workspace(id))
        store.setEntry(.workspace(id), .init(path: adopted.name, isFolder: false))
        return true
    }

    /// The zone's deletions, and in a whole fetch, which reports none, whatever synced here and is missing from it; folders
    /// from the deepest, so each is empty by the time its own deletion comes.
    private func deletions(in fetched: SyncFetchedZone, present: Set<SyncRecordID>) -> [SyncRecordID] {
        guard let store else {
            return []
        }
        var deletions = Set(fetched.deleted)
        if fetched.isWhole {
            deletions.formUnion(store.baseIDs(in: fetched.zone).filter { !present.contains($0) })
        }
        let depth = { (id: SyncRecordID) in Self.depth(store.entry(id)?.path ?? store.base(id)?.path ?? "") }
        return deletions.filter { $0.name != SyncRecordID.workspaceName }.sorted { (-depth($0), $0) < (-depth($1), $1) }
    }

    /// Another Mac's name for the workspace, unless it was renamed here after that.
    private func applyName(_ record: SyncRecord, _ id: WorkspaceID) {
        guard let store, let payload = SyncPayloads.decode(SyncPayloads.Workspace.self, from: record.payload) else {
            return
        }
        let recordID = record.id
        if let pending = store.pending(recordID), pending.editedAt.addingTimeInterval(-clockSkew) > record.trustedEditedAt,
           store.base(recordID) != nil {
            store.setBase(recordID, SyncBaseStore.Base(name: payload.name).agreeing(with: record))
            transport.enqueue([.save(recordID)])
            return
        }
        let folderBefore = registry.workspace(id)?.folderName
        guard let used = try? registry.applySyncedName(id, payload.name) else {
            report("Markneat couldn't rename “\(registry.workspace(id)?.name ?? "a workspace")” to “\(payload.name)” as another device did.")
            return
        }
        if registry.workspace(id)?.folderName != folderBefore {
            host?.workspaceRenamed(id)
        }
        store.setEntry(recordID, .init(path: used, isFolder: false))
        store.setBase(recordID, SyncBaseStore.Base(name: payload.name).agreeing(with: record))
        store.clearPending(recordID)
    }

    /// Applies another Mac's version of a file. Callers follow what moved here since the last compare first
    /// (`followMovesSinceCompare`), so the version finds the file where it is now; `folders` is `folderPlaces(in:)` as it
    /// is now, or `.none` when nothing the fetch brings is new here and no folder moved here (`queuesFolderChange`).
    func applyFile(_ record: SyncRecord, root: URL, folders: FolderPlaces) {
        guard let store else {
            return
        }
        let id = record.id
        guard let payload = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload), let content = record.content else {
            refetchAfterFailure()
            return
        }
        guard SyncFileWriter.isValidPath(payload.path) else {
            report("A file from another device has a name Markneat can't use here, so it was skipped.")
            return
        }
        let entry = store.entry(id)
        let placement = placement(of: payload.path, for: id, folders: folders, root: root)
        let open = [entry.map { root.appendingPathComponent($0.path) }, root.appendingPathComponent(placement.target)].compactMap { $0 }
        if open.contains(where: { host?.hasUnsavedEdits(at: $0) == true }) {
            SyncLog.logger.info("Held a file's change until its unsaved edits are saved")
            held.hold(record)
            return
        }
        guard let incoming = content.data() else {
            held.drop(id)
            refetchAfterFailure()
            return
        }
        let agreed = SyncBaseStore.Base(
            path: placement.agreed, digest: SyncDigest.of(incoming), origin: payload.origin, movedFrom: placement.movedFrom
        ).agreeing(with: record)
        var place = FilePlacement(
            id: id, files: files(store, in: root), target: placement.target, folders: folders, incoming: incoming, agreed: agreed,
            editedOn: Self.conflictName(of: record, editedOn: payload.editedOn), basedOn: payload.basedOn
        )
        linksArrived(in: place, from: record)
        let applied = if let entry, let local = place.files.currentDigest(of: entry, id: id) {
            applyOverLocal(&place, entry: entry, localDigest: local)
        } else {
            placeNew(&place)
        }
        // Not written, as for a locked file or a full disk: nothing is agreed, or this Mac's stale copy would go out over
        // the other's. It's tried again with the next sync.
        guard applied else {
            held.hold(record)
            return
        }
        held.drop(id, keeping: content)
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
        sharedNoteArrived(record, from: store.base(id), as: agreed)
        store.setBase(id, agreed)
        store.setBaseContent(SyncFileReader.mergeableText(incoming), for: id)
        queueIfDiffering(id)
    }

    /// What applying one file needs, passed between its steps.
    struct FilePlacement {
        let id: SyncRecordID
        let files: SyncFileWriter
        /// Where the file goes here, which can differ from where it's agreed (`placement`).
        let target: String
        /// The zone's folders, which say whether a file moved here or only with its folder.
        let folders: FolderPlaces
        let incoming: Data
        let agreed: SyncBaseStore.Base
        let editedOn: String?
        /// The version the incoming one supersedes (`SyncPayloads.File.basedOn`).
        let basedOn: String?
    }

    /// The record's file is here: moved where theirs puts it, then resolved (`SyncFileMerge.resolve`). `false` when a
    /// write or move it needed failed.
    private func applyOverLocal(_ place: inout FilePlacement, entry: SyncBaseStore.Entry, localDigest: String) -> Bool {
        let (store, path) = (place.files.store, place.target)
        let base = store.base(place.id)
        // Nothing agreed since this Mac forgot the zone: the file as last agreed before says whether it changed here.
        let agreedHere = base?.digest ?? store.priorDigest(of: entry.path, in: place.id.zone)
        // Not where its folder's move here carried it: theirs, as a rename inside the folder, applies.
        let movedHere = base != nil && entry.path != base?.path && !place.folders.carried(base?.path, to: entry.path)
        var finalPath = entry.path
        if !movedHere, entry.path != path {
            guard makeRoom(at: path, for: place.id, agreed: place.agreed, files: place.files),
                  let moved = place.files.move(entry.path, to: path) else {
                return false
            }
            finalPath = moved
            place.files.setEntry(place.id, path: finalPath)
        }
        let resolution = SyncFileMerge.resolve(.init(
            ours: localDigest, agreed: agreedHere, theirs: place.agreed.digest, hasBase: base != nil, basedOn: place.basedOn,
            origin: place.agreed.origin, isWelcome: place.id.name == SyncRecordID.welcomeName,
            isLockedThere: place.locksNote(at: finalPath)
        ))
        return carryOut(resolution, place, at: finalPath, localDigest: localDigest)
    }

    /// `false` when a write failed.
    private func carryOut(_ resolution: SyncFileMerge.Resolution, _ place: FilePlacement, at path: String, localDigest: String) -> Bool {
        switch resolution {
        case .keepOurs:
            return true
        case .takeTheirs:
            return place.files.write(place.incoming, at: path, id: place.id)
        case .setAside:
            return setAside(place, at: path, localDigest: localDigest)
        case .keepTheirsBeside:
            let kept = writeConflictCopy(place.incoming, beside: path, from: place.editedOn, files: place.files, zone: place.id.zone)
            if kept {
                SyncLog.logger.notice("Kept another Mac's version of a file as a conflict copy")
            }
            return kept
        case .merge(let overTemplates, let orElse):
            guard let merged = merged(place, at: path, overWelcomeTemplates: overTemplates) else {
                return carryOut(orElse, place, at: path, localDigest: localDigest)
            }
            let written = place.files.write(Data(merged.utf8), at: path, id: place.id)
            if written {
                SyncLog.logger.notice("Merged another Mac's version of a file with this Mac's")
            }
            return written
        }
    }

    /// `nil` when there's no agreed text, either side isn't text a merge can take, or the edits overlap.
    private func merged(_ place: FilePlacement, at path: String, overWelcomeTemplates: Bool) -> String? {
        let file = place.files.root.appendingPathComponent(path)
        if overWelcomeTemplates {
            return mergedWelcome(ours: try? Data(contentsOf: file), theirs: place.incoming)
        }
        // The base first: a video, say, has none, and isn't read whole to learn it can't merge.
        guard let base = place.files.store.baseContent(place.id).flatMap({ String(bytes: $0, encoding: .utf8) }),
              let ours = SyncFileReader.mergeableText(try? Data(contentsOf: file)).flatMap({ String(bytes: $0, encoding: .utf8) }),
              let theirs = SyncFileReader.mergeableText(place.incoming).flatMap({ String(bytes: $0, encoding: .utf8) }) else {
            return nil
        }
        return LineMerge.merge(base: base, ours: ours, theirs: theirs)
    }

    /// Theirs at the name, and this Mac's copy beside it as "Name (Conflict from this Mac)"; a copy kept
    /// already, as by an attempt whose second write failed, isn't kept again. `false` when a write failed.
    private func setAside(_ place: FilePlacement, at path: String, localDigest: String) -> Bool {
        if !place.files.hasConflictCopy(of: localDigest, beside: path, from: deviceName) {
            guard let ours = try? Data(contentsOf: place.files.root.appendingPathComponent(path)),
                  writeConflictCopy(ours, beside: path, from: deviceName, files: place.files, zone: place.id.zone) else {
                return false
            }
            SyncLog.logger.notice("Kept this Mac's version of a file beside another Mac's")
        }
        return place.files.write(place.incoming, at: path, id: place.id)
    }

    /// Moves a synced file out of the way of the record moving to `path` (`yields`). `false` when the move failed.
    private func makeRoom(at path: String, for id: SyncRecordID, agreed: SyncBaseStore.Base, files: SyncFileWriter) -> Bool {
        guard let occupant = files.store.entries(in: id.zone)
                  .first(where: { $0.key != id && !$0.value.isFolder && $0.value.path.lowercased() == path.lowercased() })?.key,
              let held = files.store.base(occupant), Self.yields(occupant, held, to: id, agreed) else {
            return true
        }
        guard let moved = files.move(path, to: files.freePath(beside: path)) else {
            return false
        }
        files.setEntry(occupant, path: moved)
        queueIfDiffering(occupant)
        return true
    }

    /// Nothing here holds the record's file: it's new, or was deleted here, which an edit from another Mac wins over. An
    /// item already at its path is the same file when it holds the same content; one never synced becomes this record's
    /// version here, the other kept as a conflict copy, unless it's claimed (`placeBesideClaim`); and of two synced records
    /// claiming one path, the one that `yields` moves to a free name. `false` when a write or move it needed failed, or it
    /// waits (`placeBesideClaim`).
    private func placeNew(_ place: inout FilePlacement) -> Bool {
        let files = place.files
        let store = files.store
        let path = place.target
        let target = files.root.appendingPathComponent(path)
        guard let occupant = WorkspaceScanner.item(at: target, path: path) else {
            return files.write(place.incoming, at: path, id: place.id)
        }
        let occupantID = store.entries(in: place.id.zone)
            .first { $0.key != place.id && $0.value.path.lowercased() == path.lowercased() }?.key
        let synced = occupantID.map { store.base($0) != nil } ?? false
        guard !occupant.isFolder else {
            return files.write(place.incoming, at: files.freePath(beside: path), id: place.id)
        }
        if occupantID == nil, let placed = placeBesideClaim(place) {
            return placed
        }
        if !synced {
            // This Mac's own, never synced: it's this record's version here.
            guard let digest = SyncDigest.ofFile(target) else {
                return false
            }
            if let occupantID {
                store.setEntry(occupantID, nil)
                store.clearPending(occupantID)
            }
            files.setEntry(place.id, path: path, digest: digest)
            guard digest != place.agreed.digest, let entry = store.entry(place.id) else {
                return true
            }
            return applyOverLocal(&place, entry: entry, localDigest: digest)
        }
        guard let occupantID, let held = store.base(occupantID) else {
            return false
        }
        guard Self.yields(occupantID, held, to: place.id, place.agreed) else {
            return files.write(place.incoming, at: files.freePath(beside: path), id: place.id)
        }
        guard let moved = files.move(path, to: files.freePath(beside: path)) else {
            return false
        }
        files.setEntry(occupantID, path: moved)
        queueIfDiffering(occupantID)
        return files.write(place.incoming, at: path, id: place.id)
    }

    /// Whether the synced file `occupant` makes way for `id` moving onto its path, as every Mac decides alike: otherwise
    /// two Macs that each moved a different file there keep moving the other's aside. A shared file yields to one outside
    /// its share, which a participant who renamed it there never saw: of two shares' files the one placed later, so one
    /// there before stays; else the greater ID.
    private static func yields(
        _ occupant: SyncRecordID, _ held: SyncBaseStore.Base, to id: SyncRecordID, _ agreed: SyncBaseStore.Base
    ) -> Bool {
        let shareRoot = { (name: String, base: SyncBaseStore.Base) in base.shareName != nil ? name : base.parent }
        let (moving, staying) = (shareRoot(id.name, agreed), shareRoot(occupant.name, held))
        let later = (held.placedAt ?? .distantPast, occupant.name) > (agreed.placedAt ?? .distantPast, id.name)
        return moving == staying ? id < occupant : moving == nil || staying == nil ? staying != nil : later
    }
}
