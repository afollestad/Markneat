import Foundation

/// Another Mac's folders as they arrive: made, moved with what they hold, and settled when two records claim one.
extension WorkspaceSync {
    /// Applies another Mac's version of a folder. Callers follow what moved here since the last compare first
    /// (`followMovesSinceCompare`); `folders` is `folderPlaces(in:)` (`.none` when nothing needs it), and `arriving` the
    /// fetch's folders' paths, lowercased (`placement`). `true` when it moved the folder or changed where it's agreed to be,
    /// which changes `folderPlaces` for what applies after it.
    @discardableResult
    func applyFolder(_ record: SyncRecord, _ payload: SyncPayloads.Folder, root: URL, folders: FolderPlaces, arriving: Set<String>) -> Bool {
        let before = store?.base(record.id)
        // Back at its agreed path out of a folder that moved is moved here as well.
        let movedHere = store?.entry(record.id).map {
            $0.path != before?.path || before?.carriedTo != nil || folders.movedHere(holding: $0.path) != nil
        } ?? false
        let moved = placeFolder(record, payload, root: root, folders: folders, arriving: arriving)
        noteMove(of: record.id, from: before)
        // Not where only another Mac moved it: what it left behind here, its new name taken, didn't move back.
        if movedHere {
            noteCarriedOff(by: record.id, from: before)
        }
        return moved || store?.base(record.id)?.path != before?.path
    }

    /// Applies another Mac's versions of folders here, each once its place is free (`foldersToMove`).
    func moveFolders(
        _ folders: [(SyncRecord, SyncPayloads.Folder)],
        root: URL,
        places: inout FolderPlaces,
        placesNow: () -> FolderPlaces,
        arriving: Set<String>
    ) {
        var remaining = folders
        // Each folder put aside, with those in it.
        var aside: [SyncRecordID: Set<SyncRecordID>] = [:]
        while !remaining.isEmpty {
            let ready: [Int]
            switch foldersToMove(remaining.map(\.0), folders: places, root: root, arriving: arriving) {
            case .ready(let free):
                ready = free
            case .aside(let index) where aside[remaining[index].0.id] == nil:
                let id = remaining[index].0.id
                guard let held = putAside(id, root: root, arriving: arriving) else {
                    // Moved on regardless, others would join what's in it.
                    refetchAfterFailure()
                    places = placesNow()
                    return
                }
                aside[id] = held
                places = self.places(placesNow(), aside: aside)
                continue
            case .aside:
                ready = Array(remaining.indices)
            }
            var applied: Set<Int> = []
            var moved: [String] = []
            for index in ready {
                let (record, payload) = remaining[index]
                let left = store?.entry(record.id)?.path
                // What a folder moved just now took along may no longer be ready.
                guard !moved.contains(where: { left?.hasPrefix($0 + "/") == true }) else {
                    continue
                }
                applied.insert(index)
                let changed = applyFolder(record, payload, root: root, folders: places, arriving: arriving)
                guard aside.removeValue(forKey: record.id) != nil || changed else {
                    continue
                }
                places = self.places(placesNow(), aside: aside)
                guard let place = store?.entry(record.id)?.path else {
                    break
                }
                moved.append(place)
                // Nor may one that goes into it, where another it took along may be still to leave.
                let isEntered = remaining.indices.contains { other in
                    !applied.contains(other) && remaining[other].1.path.hasPrefix(payload.path + "/")
                        && store?.entry(remaining[other].0.id)?.path.hasPrefix(place + "/") != true
                }
                if isEntered {
                    break
                }
            }
            remaining = remaining.indices.filter { !applied.contains($0) }.map { remaining[$0] }
        }
    }

    /// `places` while folders are put aside: where one is then is no place another Mac's version means.
    private func places(_ places: FolderPlaces, aside: [SyncRecordID: Set<SyncRecordID>]) -> FolderPlaces {
        guard let store, !aside.isEmpty else {
            return places
        }
        var places = places
        places.aside = aside.values.reduce(into: []) { $0.formUnion($1) }
        let paths = Set(places.aside.compactMap { store.entry($0)?.path })
        places.moved.removeAll { paths.contains($0.path) }
        return places
    }

    /// Moves the folder `id` to a free name beside its place, for others to go there before it goes on itself: it and the
    /// folders in it, or `nil` when it couldn't. Not to a hidden name: should Markneat end before it goes on, its notes would
    /// be out of sight.
    private func putAside(_ id: SyncRecordID, root: URL, arriving: Set<String>) -> Set<SyncRecordID>? {
        guard let store, let path = store.entry(id)?.path else {
            return nil
        }
        let files = files(store, in: root)
        guard let aside = files.move(path, to: files.freePath(beside: path, avoiding: arriving)) else {
            return nil
        }
        let held = store.entries(in: id.zone).filter { $0.value.isFolder && $0.value.path.hasPrefix(path + "/") }
        moveEntries(at: path, to: aside, in: id.zone)
        return Set(held.keys).union([id])
    }

    /// Notes where the folder `id` was agreed to be before a move of it agreed now, more than a change of case, for what
    /// another Mac still sends there (`SyncBaseStore.setEarlierPath`): where the server's version last put it, which a
    /// folder carried with the one holding it keeps (`Base.movedFrom`), so every Mac notes the place the Mac that moved
    /// it does, whether its own version comes with that move or later.
    func noteMove(of id: SyncRecordID, from earlier: SyncBaseStore.Base?) {
        guard let earlier else {
            return
        }
        let before = earlier.movedFrom ?? earlier.path
        // Back where it was, it left the place other Macs had it at meanwhile.
        noteMove(of: id, from: before == store?.base(id)?.path ? earlier.carriedTo ?? earlier.path : before)
    }

    private func noteMove(of id: SyncRecordID, from before: String?) {
        guard let store, let before, let after = store.base(id)?.path, before.lowercased() != after.lowercased() else {
            return
        }
        store.setEarlierPath(before, of: id)
    }

    /// Follows other Macs as they take what they have in the folder `id` along (`moveEntries`), a move of it agreed now
    /// (`Base.carriedTo`). An item back at its agreed path here, as in a new folder given the old name, differs in nothing
    /// else, so it's queued here.
    func noteCarriedOff(by id: SyncRecordID, from earlier: SyncBaseStore.Base?) {
        guard let store, let old = earlier?.carriedTo ?? earlier?.path, let base = store.base(id),
              let new = base.carriedTo ?? base.path, old != new else {
            return
        }
        // As where two folders swap names: what another folder brought there goes on with that one.
        let isTaken = !store.folders(agreedAt: old, in: id.zone).subtracting([id.name]).isEmpty
        for item in store.baseIDs(in: id.zone).sorted() {
            guard let base = store.base(item), let path = base.path, let theirs = base.carriedTo ?? base.path,
                  theirs.hasPrefix(old + "/") else {
                continue
            }
            if !isTaken || base.carriedTo == nil {
                store.setBroughtTo(new + theirs.dropFirst(old.count), of: item)
            }
            if store.entry(item)?.path == path {
                queueIfDiffering(item)
            }
        }
    }

    /// `applyFolder`'s work; `true` when it moved the folder here, and with it what it holds.
    private func placeFolder(_ record: SyncRecord, _ payload: SyncPayloads.Folder, root: URL, folders: FolderPlaces, arriving: Set<String>) -> Bool {
        guard let store else {
            return false
        }
        guard SyncFileWriter.isValidPath(payload.path) else {
            report("A folder from another device has a name Markneat can't use here, so it was skipped.")
            return false
        }
        let id = record.id
        var moved = false
        let placement = placement(of: payload.path, for: id, folders: folders, root: root, arriving: arriving)
        let path = besideAFile(placement.target, for: id, root: root, arriving: arriving)
        var agreed = placement.base().agreeing(with: record)
        agreed.broughtTo = store.carriedTo(id, from: placement.agreed)
        let target = root.appendingPathComponent(path, isDirectory: true)
        if let entry = store.entry(id), entry.path != path {
            let base = store.base(id)
            if movedItself(id, to: entry.path, folders: folders) {
                // Moved here too: this Mac's place goes out over the other's.
                store.setBase(id, agreed)
                transport.enqueue([.save(id)])
                return false
            }
            let current = root.appendingPathComponent(entry.path, isDirectory: true)
            // A rename that changes only case finds its own folder at the target, which isn't taken; a file now where the
            // folder was isn't it.
            if Self.isFolder(current), !FileNames.isTaken(target, excluding: current) {
                guard files(store, in: root).move(entry.path, to: path) == path else {
                    refetchAfterFailure()
                    return false
                }
                moveEntries(at: entry.path, to: path, in: id.zone)
                if entry.path != base?.path {
                    sendCarried(in: path, of: id.zone)
                }
                moved = true
            } else if FileManager.default.fileExists(atPath: current.path), takesIn(path, for: id, root: root, folders: folders) {
                merge(entry.path, into: path, root: root, in: id.zone)
                moved = true
            }
        }
        guard claimFolder(path, for: id, root: root, agreed: agreed) else {
            return moved
        }
        guard SyncFileWriter.onDisk(path, in: root) != nil, (try? CoordinatedFiles.makeFolder(target)) != nil else {
            report("Markneat couldn't make the folder “\(target.lastPathComponent)” from another device. It tries again with the next sync.")
            refetchAfterFailure()
            return moved
        }
        let item = WorkspaceScanner.item(at: target, path: path)
        store.setEntry(id, .init(item, at: path, isFolder: true))
        store.setBase(id, agreed)
        // Placed inside a folder moved here, it goes out from there (`placement`).
        queueIfDiffering(id)
        return moved
    }

    /// Where a folder goes that's to be at `path`: beside a file holding its name there, as an extensionless `Archive` made
    /// while the workspace was kept apart, as a file goes beside a folder (`placeNew`), since making it there fails every
    /// fetch, or a link, as what's put where one leads counts as deleted; at a name no folder arriving (lowercased) takes
    /// either. Its new name goes out (`queueIfDiffering`), and its old one stays known once that's agreed (`noteMove`), for
    /// what's still to come there.
    private func besideAFile(_ path: String, for id: SyncRecordID, root: URL, arriving: Set<String>) -> String {
        let url = root.appendingPathComponent(path)
        guard let store, FileNames.exists(url), WorkspaceScanner.item(at: url, path: path)?.isFolder != true else {
            return path
        }
        // One beside it already stays there.
        let current = store.entry(id).map { root.appendingPathComponent($0.path) }
        return files(store, in: root).freePath(beside: path, excluding: current, avoiding: arriving)
    }

    /// Whether a folder at `path` takes in what `id`'s holds: one no synced record here holds but `id`'s, as one made by a
    /// file of `id`'s folder that another Mac sent ahead of the folder's own move, which a compare since records as new; or
    /// one this Mac put there, unheard by the Mac that moved `id`'s, since only one of the two stays (`claimFolder`). Another
    /// Mac's may still be to leave, as when it swapped the two and only one move is here yet.
    func takesIn(_ path: String, for id: SyncRecordID, root: URL, folders: FolderPlaces) -> Bool {
        guard let store, Self.isFolder(root.appendingPathComponent(path)), let path = SyncFileWriter.onDisk(path, in: root) else {
            return false
        }
        return !store.entries(in: id.zone).contains { other, entry in
            guard other != id, entry.isFolder, entry.path.lowercased() == path.lowercased(), let base = store.base(other) else {
                return false
            }
            return base.isSavedHere != true && !movedItself(other, to: entry.path, folders: folders)
        }
    }

    /// Settles which record holds the folder at `path` when another here claims it too, as when two Macs each made it
    /// before syncing: one never synced becomes this record's; of two synced, the lesser ID keeps it, as every Mac decides
    /// alike, and the other record goes (`applyDeletion` then leaves the folder to the one that kept it). `false` when
    /// this record is the one that goes.
    private func claimFolder(_ path: String, for id: SyncRecordID, root: URL, agreed: SyncBaseStore.Base) -> Bool {
        guard let store else {
            return false
        }
        let path = files(store, in: root).onDisk(path)
        let claimant = store.entries(in: id.zone).first { $0.key != id && $0.value.isFolder && $0.value.path.lowercased() == path.lowercased() }
        guard let other = claimant?.key else {
            return true
        }
        guard store.base(other) != nil else {
            store.setEntry(other, nil)
            store.clearPending(other)
            return true
        }
        let going = id < other ? other : id
        store.setEntry(going, nil)
        store.notePending(going, fingerprint: nil, at: now())
        // A deletion goes out only after a fetch begun since, so another sync follows for it.
        queueLocal([.delete(going)])
        scheduleLocalSync()
        if going == id {
            store.setBase(id, agreed)
            return false
        }
        return true
    }

    /// Moves what the folder at `old` holds into the one at `new`, then removes it, not to the Trash,
    /// which would gain one at every such move, once it holds no file: left behind, it would sync as a folder of its own.
    /// What can't move, its name taken there, keeps it.
    private func merge(_ old: String, into new: String, root: URL, in zone: SyncZone) {
        mergeContents(of: old, into: new, root: root, in: zone)
        let source = root.appendingPathComponent(old, isDirectory: true)
        CoordinatedFiles.removeIfEmpty(source)
        if Self.isFolder(source), !Self.holdsFiles(source) {
            _ = try? trash.trash(source)
        }
    }

    /// Moves each item in `old` into `new` with its entries, merging a folder into one of its name there, as a deeper
    /// file of it moved there first makes.
    private func mergeContents(of old: String, into new: String, root: URL, in zone: SyncZone) {
        let source = root.appendingPathComponent(old, isDirectory: true)
        // Hidden ones too, which a move of the folder would carry.
        for child in (try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [] {
            let name = child.lastPathComponent
            let destination = root.appendingPathComponent(new).appendingPathComponent(name)
            if !FileNames.isTaken(destination, excluding: nil) {
                if (try? CoordinatedFiles.move(child, to: destination)) != nil {
                    moveEntries(at: old + "/" + name, to: new + "/" + name, in: zone)
                }
            } else if Self.isFolder(child), Self.isFolder(destination) {
                mergeContents(of: old + "/" + name, into: new + "/" + name, root: root, in: zone)
                moveEntries(at: old + "/" + name, to: new + "/" + name, in: zone, contents: false)
                CoordinatedFiles.removeIfEmpty(child)
            }
        }
    }

    /// Whether `url` is a folder itself, not a link to one, which a merge must never walk into.
    static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Whether `folder` holds a file at any depth, hidden ones aside; one that can't be read counts as holding one.
    private static func holdsFiles(_ folder: URL) -> Bool {
        var failed = false
        guard let items = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles, errorHandler: { _, _ in
                failed = true
                return false
            }
        ) else {
            return true
        }
        for case let url as URL in items where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            return true
        }
        return failed
    }

    /// Sends again, from where it is now, what the folder now at `path` carried: only this Mac had the folder at its last
    /// place, so no other Mac can tell where what was sent from there belongs.
    private func sendCarried(in path: String, of zone: SyncZone) {
        guard let store else {
            return
        }
        for (id, entry) in store.entries(in: zone) where entry.path.hasPrefix(path + "/") {
            guard var base = store.base(id), let sent = base.movedFrom else {
                continue
            }
            base.path = sent
            base.movedFrom = nil
            store.setBase(id, base)
            queueIfDiffering(id)
        }
    }

    /// Sends again, from where it is now, what this Mac last saved in a folder another Mac then moved, once one of `folders`
    /// (lowercased paths), just made or moved there, takes the old place: a Mac hearing of it only now would put it in that
    /// one (`placement`), and the Mac that moved the folder may not have known of it.
    func sendCarriedOff(from folders: Set<String>, in zone: SyncZone) {
        guard let store, !folders.isEmpty else {
            return
        }
        for id in store.baseIDs(in: zone) {
            guard var base = store.base(id), base.isSavedHere == true, base.isSentAgain != true, let sent = base.movedFrom,
                  store.entry(id)?.path == base.path, folders.contains(where: { sent.lowercased().hasPrefix($0 + "/") }) else {
                continue
            }
            base.isSentAgain = true
            store.setBase(id, base)
            queueIfDiffering(id)
        }
    }

    /// Follows an item's move with everything it holds: its entry and theirs, and what's agreed of them, since every Mac
    /// takes them along; until a version names the new path, one from a Mac that hadn't seen the move still names the old
    /// place (`Base.movedFrom`). It moves the entry and base at exactly `old` too, and without `contents`
    /// only those; for a folder's own move, `applyFolder` sets its entry and base after. The workspace's own record,
    /// whose entry holds its name, never moves.
    private func moveEntries(at old: String, to new: String, in zone: SyncZone, contents: Bool = true) {
        guard let store else {
            return
        }
        moveClaims(at: old, to: new, in: zone, contents: contents)
        let moved = { (path: String) -> String? in
            path == old ? new : contents && path.hasPrefix(old + "/") ? new + "/" + path.dropFirst(old.count + 1) : nil
        }
        for (id, entry) in store.entries(in: zone) where id.name != SyncRecordID.workspaceName {
            if let path = moved(entry.path) {
                var entry = entry
                entry.path = path
                store.setEntry(id, entry)
                store.noteBrought(id)
            }
        }
        for id in store.baseIDs(in: zone) {
            guard var base = store.base(id) else {
                continue
            }
            if let left = base.leftFrom.flatMap(moved) {
                base.leftFrom = left
                store.setBase(id, base)
            }
            // Every Mac takes the item along from where the others have it, which its path need not be.
            let carried = base.carriedTo.map { moved($0) ?? $0 }
            guard let path = base.path, let new = moved(path) else {
                if let carried, carried != base.carriedTo {
                    store.setBroughtTo(carried, of: id)
                }
                continue
            }
            base.movedFrom = base.movedFrom ?? path
            // One that names the old path, the item brought back there, would read as `carriedTo` now.
            base.broughtTo = carried
            base.path = new
            store.setBase(id, base)
            if id.name.hasPrefix(SyncRecordID.folderPrefix) {
                // As on the Mac that moved it, which saves each folder at its new place (`saved`).
                noteMove(of: id, from: base.movedFrom)
            }
        }
    }
}
