import Foundation

/// Reading and writing a workspace's files for sync: every write and move coordinated, so an open document reloads or
/// follows, and each recorded as its entry, so the next reconcile finds nothing new.
extension WorkspaceSync {
    /// The digest of the file `entry` names as it is now, computed again only when it changed since it was last read,
    /// or `nil` when it's gone.
    func currentDigest(of entry: SyncBaseStore.Entry, id: SyncRecordID, root: URL) -> String? {
        let url = root.appendingPathComponent(entry.path)
        guard let item = WorkspaceScanner.item(at: url, path: entry.path), !item.isFolder else {
            return nil
        }
        if item.size == entry.size, item.modified == entry.modified, item.fileID == entry.fileID, let digest = entry.digest {
            return digest
        }
        guard let digest = SyncDigest.ofFile(url) else {
            return nil
        }
        store?.setEntry(id, .init(path: entry.path, isFolder: false, digest: digest, size: item.size, modified: item.modified, fileID: item.fileID))
        return digest
    }

    /// Lets go of a record skipped as already agreed: its downloaded copy, which nothing else removes, and its text kept
    /// as the agreed content for merging when that's missing, as after this Mac's save of it went out unrecorded.
    func skipAgreed(_ record: SyncRecord) {
        guard let content = record.content else {
            return
        }
        if record.type == .file, store?.baseContent(record.id) == nil {
            store?.setBaseContent(Self.mergeableText(content.data()), for: record.id)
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

    /// Writes `data` at `path` through a coordinated write, so an open document reloads, and records it as the entry;
    /// `false` when it couldn't be written, as for a locked file or a full disk.
    func write(_ data: Data, at path: String, id: SyncRecordID, root: URL) -> Bool {
        let url = root.appendingPathComponent(path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try CoordinatedFiles.write(data, to: url)
        } catch {
            report("Markneat couldn't save “\(url.lastPathComponent)” from another Mac. It tries again with the next sync.")
            return false
        }
        setEntry(id, path: path, root: root, digest: SyncDigest.of(data))
        return true
    }

    /// Saves `data`, `mac`'s version of the file at `path`, beside it as "Name (Conflict from Mac)", which syncs as a file
    /// of its own; `false` when it couldn't be written.
    func writeConflictCopy(_ data: Data, beside path: String, from mac: String?, root: URL, zone: SyncZone) -> Bool {
        let url = root.appendingPathComponent(path)
        let stem = Self.conflictStem(url.deletingPathExtension().lastPathComponent, from: mac, pathExtension: url.pathExtension)
        let copy = FileNames.unique(stem: stem, pathExtension: url.pathExtension, in: url.deletingLastPathComponent())
        do {
            try CoordinatedFiles.write(data, to: copy)
        } catch {
            report("Markneat couldn't save a conflict copy of “\(url.lastPathComponent)”. It tries again with the next sync.")
            return false
        }
        // A new file, which what an earlier one at its path held before this Mac forgot the zone mustn't claim to follow.
        let copyPath = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(copy.lastPathComponent)
        store?.dropPriorDigest(of: copyPath, in: zone)
        if let workspace = zone.workspace {
            dirtyWorkspaces.insert(workspace)
            // A withdrawal waits for it to go up too (`isUp`).
            if store?.state.outgoingWithdrawals.contains(workspace) == true {
                uncompared.insert(workspace)
            }
        }
        scheduleLocalSync()
        return true
    }

    /// Whether a conflict copy of this Mac's version holding `digest` is beside `path` already (`writeConflictCopy`).
    func hasConflictCopy(of digest: String, beside path: String, root: URL) -> Bool {
        let url = root.appendingPathComponent(path)
        let stem = Self.conflictStem(url.deletingPathExtension().lastPathComponent, from: macName, pathExtension: url.pathExtension)
        let siblings = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return siblings.contains { sibling in
            sibling.pathExtension == url.pathExtension && FileNames.isVariant(sibling.deletingPathExtension().lastPathComponent, of: stem)
                && SyncDigest.ofFile(sibling) == digest
        }
    }

    /// "Stem (Conflict from Mac)", shortened to leave a name the file system takes (255 bytes) with its extension and a
    /// " N" to make it unique; a Mac's name can hold `/` or `:`, which a file name can't.
    static func conflictStem(_ stem: String, from mac: String?, pathExtension: String) -> String {
        var name = (mac ?? "").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = "Another Mac"
        }
        while name.utf8.count > 60 {
            name.removeLast()
        }
        let suffix = " (Conflict from \(name))"
        let room = 255 - (pathExtension.isEmpty ? 0 : pathExtension.utf8.count + 1) - 4 - suffix.utf8.count
        var shortened = stem
        while shortened.utf8.count > room, !shortened.isEmpty {
            shortened.removeLast()
        }
        return shortened + suffix
    }

    /// Moves the item at `old` to `new`, or a free name beside it when something else holds `new` (a rename that changes
    /// only case keeps it), returning where it went; `nil` when it couldn't be moved.
    func move(_ old: String, to new: String, root: URL) -> String? {
        let source = root.appendingPathComponent(old)
        let isTaken = FileNames.isTaken(root.appendingPathComponent(new), excluding: source)
        let destination = isTaken ? freePath(beside: new, root: root, excluding: source) : new
        let target = root.appendingPathComponent(destination)
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try CoordinatedFiles.move(source, to: target)
            return destination
        } catch {
            report("Markneat couldn't move “\(source.lastPathComponent)” as another Mac did. It tries again with the next sync.")
            return nil
        }
    }

    /// `path`, or the first `name N` beside it that holds nothing but `excluding`, and that no path in `avoiding`
    /// (lowercased, as items arriving) names.
    func freePath(beside path: String, root: URL, excluding: URL? = nil, avoiding: Set<String> = []) -> String {
        let url = root.appendingPathComponent(path)
        let parent = (path as NSString).deletingLastPathComponent
        let inParent = { (name: String) in parent.isEmpty ? name : parent + "/" + name }
        let free = FileNames.unique(
            stem: url.deletingPathExtension().lastPathComponent,
            pathExtension: url.pathExtension,
            in: url.deletingLastPathComponent(),
            excluding: excluding
        ) { avoiding.contains(inParent($0.lastPathComponent).lowercased()) }
        return inParent(free.lastPathComponent)
    }

    /// Records the file at `path` as `id`'s entry, as it is on disk now.
    func setEntry(_ id: SyncRecordID, path: String, root: URL, digest: String? = nil) {
        let url = root.appendingPathComponent(path)
        let item = WorkspaceScanner.item(at: url, path: path)
        let known = digest ?? store?.entry(id)?.digest ?? SyncDigest.ofFile(url)
        store?.setEntry(id, .init(path: path, isFolder: false, digest: known, size: item?.size, modified: item?.modified, fileID: item?.fileID))
    }

    /// Queues `id` when this Mac holds it differently from what was agreed, and otherwise forgets any edit queued.
    func queueIfDiffering(_ id: SyncRecordID) {
        guard let store else {
            return
        }
        guard let entry = store.entry(id) else {
            store.clearPending(id)
            return
        }
        let base = store.base(id)
        let differs = base == nil || base?.path != entry.path || (!entry.isFolder && base?.digest != entry.digest)
        if differs {
            store.notePending(id, fingerprint: entry.path + "|" + (entry.digest ?? ""), at: now())
            transport.enqueue([.save(id)])
        } else {
            if store.pending(id)?.isDeletion == true {
                // Another Mac's edit won over a deletion still queued: a save, which finds nothing to send, replaces it.
                transport.enqueue([.save(id)])
            }
            store.clearPending(id)
        }
    }

    // MARK: - Paths

    static func depth(_ path: String) -> Int {
        path.split(separator: "/").count
    }

    /// Whether a path from another Mac stays inside its workspace and names something sync would list: relative, with
    /// no empty, `.`, `..`, or hidden component.
    static func isValidPath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 1_024, !path.hasPrefix("/"), !path.contains("\0") else {
            return false
        }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { component in
            !component.isEmpty && !component.hasPrefix(".") && component.utf8.count <= 255
        }
    }

    /// Another Mac's deletion of an item: gone here too, unless it changed here since, or a folder holds something new.
    func applyDeletion(_ id: SyncRecordID, root: URL) {
        guard let store else {
            return
        }
        let base = store.base(id)
        store.removeBase(id)
        store.clearPending(id)
        dropHeld(id)
        guard let entry = store.entry(id) else {
            return
        }
        let url = root.appendingPathComponent(entry.path)
        if entry.isFolder {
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
            } else {
                // Holding something new here: it stays, and syncs as a folder of its own again.
                queueIfDiffering(id)
            }
            return
        }
        guard let local = currentDigest(of: entry, id: id, root: root) else {
            store.setEntry(id, nil)
            return
        }
        guard let base, local == base.digest, entry.path == base.path, host?.hasUnsavedEdits(at: url) != true,
              (try? trash.trash(url)) != nil else {
            // Changed here since: the edit wins, and goes out as the file again.
            queueIfDiffering(id)
            return
        }
        store.setEntry(id, nil)
    }
}
