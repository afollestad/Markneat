import Foundation

/// A workspace's files as sync applies another Mac's changes to them (`SyncFileWriter`), and what that leaves to send.
extension WorkspaceSync {
    /// Lets go of a record skipped as already agreed: its downloaded copy, which nothing else removes, and its text kept
    /// as the agreed content for merging when that's missing, as after this Mac's save of it went out unrecorded.
    func skipAgreed(_ record: SyncRecord) {
        guard let content = record.content else {
            return
        }
        if record.type == .file, store?.baseContent(record.id) == nil {
            store?.setBaseContent(SyncFileReader.mergeableText(content.data()), for: record.id)
        }
        if case .file(let staged) = content {
            try? FileManager.default.removeItem(at: staged)
        }
    }

    /// `id`'s folder to sync, or `nil` when it isn't here, or when it moved or was replaced outside Markneat
    /// (`InternalWorkspaceRegistry.intactDirectory`), saying so: it syncs again once it's back, and the next launch
    /// follows it within `Workspaces/`.
    func syncRoot(of id: WorkspaceID) -> URL? {
        guard let workspace = registry.workspace(id) else {
            return nil
        }
        guard let root = registry.intactDirectory(for: id) else {
            let issue = "“\(workspace.name)”'s folder was moved or replaced outside Markneat, so it doesn't sync until it's back "
                + "or Markneat opens again."
            movedIssues[id] = issue
            report(issue)
            return nil
        }
        if let issue = movedIssues.removeValue(forKey: id) {
            issues.removeAll { $0 == issue }
        }
        return root
    }

    /// Holds a workspace whose folder is away (`syncRoot`) in `rejoining`, as the fetch applying its zone skips it: what
    /// that skips comes with the whole fetch asked for once it's back (`reconcile`) or followed (`resume`). Applying its
    /// zone later in a fetch lets go of `heldAway`, which a fetch that never finishes would otherwise leave set.
    func holdAway(_ id: WorkspaceID) {
        store?.update { $0.rejoining.insert(id) }
        heldAway.insert(id)
    }

    /// Tells the host of each file sync finds or puts at another path, a folder's one by one, so what the app keeps of a
    /// note goes with it, and can be let go of once it's locked.
    func tellHostOfMoves() {
        store?.fileMoved = { [weak self] id, old, new in
            if case .workspace(let workspace) = id.zone {
                self?.host?.fileMoved(from: old, in: workspace, to: new, in: workspace)
            }
        }
        shared?.store?.fileMoved = { [weak self] id, old, new in
            if let shared = self?.shared, !shared.isRelocating, let workspace = shared.root(of: id).flatMap(shared.placed)?.workspace {
                self?.host?.fileMoved(from: old, in: workspace, to: new, in: workspace)
            }
        }
    }

    /// What applies another device's files under `root`, a workspace's folder, for `store`; `record`'s, when given.
    func files(_ store: SyncBaseStore, in root: URL, of record: SyncRecord? = nil) -> SyncFileWriter {
        SyncFileWriter(
            store: store, root: root, trash: trash, marksDownload: marksDownload, isOthersFile: record?.isOthersFile == true, report: report
        ) { [weak self] url in
            if let (workspace, path) = self?.workspaceItem(at: url) {
                self?.host?.noteLocked(at: path, in: workspace)
            }
        }
    }

    /// `SyncBaseStore.State.clockSkew`.
    var clockSkew: TimeInterval {
        store?.state.clockSkew ?? 0
    }

    /// Whom a conflict copy of `record` is named for: no one for this account's other Macs' shared versions, which carry
    /// this account's name, not the Mac's.
    static func conflictName(of record: SyncRecord, editedOn: String?) -> String? {
        record.modifiedBy == .thisAccount && record.schemaVersion >= SyncPayloads.sharedSchemaVersion ? nil : editedOn
    }

    /// Saves `editor`'s version of the file of `place` beside `path` (`SyncFileWriter.writeConflictCopy`) as a file of the
    /// workspace's own, which goes out with the next compare; `false` when it couldn't be written.
    func writeConflictCopy(
        _ data: Data, beside path: String, from editor: String?, isTheirs: Bool = false, of place: FilePlacement
    ) -> Bool {
        let (files, zone) = (place.files, place.id.zone)
        if place.isOthers || files.store.links(of: place.id) != nil && !files.store.isOffered(place.id) {
            noteCopy(data, of: path, in: zone, original: place.id)
        }
        guard let copyPath = files.writeConflictCopy(data, beside: path, from: editor, isTheirs: isTheirs) else {
            return false
        }
        sendNewFile(at: copyPath, files: files, zone: zone)
        return true
    }

    /// Has the links of `data`, about to be kept beside the note at `path` as one of `zone`'s own, count as other people's
    /// should the person share it, as someone they shared that note with may have written them; but for those kept of
    /// `original`, that note's record.
    func noteCopy(_ data: Data, of path: String, in zone: SyncZone, original: SyncRecordID? = nil) {
        guard let store, MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: path)) else {
            return
        }
        let root = zone.workspace.flatMap(registry.intactDirectory) ?? store.directory
        // An empty one's digest is every new note's too.
        guard SharedMedia.links(in: data, at: path, in: root, keys: nil)?.links.isEmpty != true else {
            return
        }
        // A locked copy keeps nothing in the clear.
        let isKept = original.flatMap(store.links).map { !LockedNoteEnvelope.isLocked(data) || $0.data.isEmpty || $0.isSealed } == true
        store.leaveLinksUnread(holding: SyncDigest.of(data), in: zone, copyOf: isKept ? original : nil)
        // Now, or a crash once the copy is there has its links read as added here.
        store.save()
    }

    /// Has the next compare send the file at `path`, which sync just put there as one of the workspace's own.
    func sendNewFile(at path: String, files: SyncFileWriter, zone: SyncZone) {
        // What an earlier file at its path held before this Mac forgot the zone mustn't claim to follow.
        files.store.dropPriorDigest(of: path, in: zone)
        if let workspace = zone.workspace {
            dirtyWorkspaces.insert(workspace)
            // A withdrawal waits for it to go up too (`isUp`).
            if files.store.state.outgoingWithdrawals.contains(workspace) {
                uncompared.insert(workspace)
            }
        }
        scheduleLocalSync()
    }

    /// Queues `id` when it has something to send (`differs`), and otherwise forgets any edit queued.
    func queueIfDiffering(_ id: SyncRecordID) {
        guard let store else {
            return
        }
        guard let entry = store.entry(id) else {
            if store.base(id) != nil, !id.name.hasPrefix(SyncRecordID.folderPrefix) {
                // Agreed after the compare that found it gone, as a save that was out then; a deletion that compare queued
                // stays as it was (`notePending`), with the person's answer.
                store.notePending(id, fingerprint: nil, at: now())
                transport.enqueue([.delete(id)])
            } else {
                store.clearPending(id)
            }
            return
        }
        if differs(id, entry) {
            store.notePending(id, fingerprint: fingerprint(of: id, entry), at: now())
            transport.enqueue([.save(id)])
        } else {
            if store.pending(id)?.isDeletion == true {
                // Another Mac's edit won over a deletion still queued: a save, which finds nothing to send, replaces it.
                transport.enqueue([.save(id)])
            }
            store.clearPending(id)
        }
    }

    /// Whether `id`, here as `entry`, has something to send, as far as it alone tells (`SyncBaseStore.isOwedBack`).
    func differs(_ id: SyncRecordID, _ entry: SyncBaseStore.Entry) -> Bool {
        guard let base = store?.base(id), base.path == entry.path, base.carriedTo == nil, base.isSentAgain != true else {
            return true
        }
        return !entry.isFolder && (base.digest != entry.digest || changesShare(id))
    }

    static func depth(_ path: String) -> Int {
        path.split(separator: "/").count
    }

    /// Another Mac's deletion of an item: gone here too, unless it changed here since, or a folder holds something new.
    func applyDeletion(_ id: SyncRecordID, root: URL) {
        guard let store else {
            return
        }
        // One moved back to its agreed path here since another Mac took it along was moved here, as anywhere else.
        let base = store.wasMovedBack(id) ? nil : store.base(id)
        store.removeBase(id)
        store.clearPending(id)
        held.drop(id)
        guard let entry = store.entry(id) else {
            return
        }
        if entry.isFolder {
            let url = root.appendingPathComponent(entry.path)
            let claimed = store.entries(in: id.zone).contains {
                $0.key != id && $0.value.isFolder && $0.value.path.lowercased() == entry.path.lowercased()
            }
            guard !claimed else {
                // Another record holds the folder here (`claimFolder`): only this record goes.
                store.setEntry(id, nil)
                return
            }
            let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            if children.isEmpty, (try? trash.trash(url)) != nil {
                store.setEntry(id, nil)
            } else if holdsOnlyClaims(entry.path, root: root, in: id.zone) {
                // Kept for what's claimed, it no longer syncs as a folder (`unclaimed`).
                store.setEntry(id, nil)
            } else {
                // Holding something new here: it stays, and syncs as a folder of its own again.
                queueIfDiffering(id)
            }
            return
        }
        if !files(store, in: root).trashUnchanged(id, entry: entry, agreed: base, hasUnsavedEdits: { self.host?.hasUnsavedEdits(at: $0) == true }) {
            // It stays, and goes out as the file again.
            queueIfDiffering(id)
        }
    }
}
