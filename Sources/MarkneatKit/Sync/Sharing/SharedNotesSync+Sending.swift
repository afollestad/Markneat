import Foundation

/// What one save of a shared file carries, as its base once saved.
struct SharedSend {
    /// The file's path in its owner's workspace.
    let path: String
    let digest: String
    /// Its name here (`SyncBaseStore.Base.name`).
    let name: String
    /// A text file's content, kept for merging; `nil` when the save leaves the server's content as it is.
    let text: Data?
    let sendsContent: Bool
    var staged: URL?
}

/// A save whose result never came, as `SharedSend` carried it.
struct UnconfirmedSave {
    let path: String
    let name: String
    let digest: String
}

/// Changes made here to the notes shared with this account, on their way to their owners. Only saves of files the shares
/// hold go, and the deletions that leave a share (`leave`): a file deleted here is written again (`claimsFound`), and a
/// folder never syncs. A file renamed here renames it for everyone, but moving it only moves it here: what goes out keeps
/// the folder its owner gave it.
extension SharedNotesSync {
    /// Sends what changed here since agreed. `retryingFailures`, as for Sync Now, sends again what failed.
    func send(retryingFailures: Bool) async {
        guard let store, isStarted, sync.syncsWorkspaces else {
            return
        }
        if retryingFailures {
            failedSends = [:]
        }
        transport.enqueue(owed().map { .save($0) } + leaveDeletions().map { .delete($0) })
        await transport.sendChanges()
        guard store === self.store else {
            return
        }
        store.save()
    }

    /// The files placed here whose content or name changed since agreed (`owes`).
    func owed() -> [SyncRecordID] {
        guard let store else {
            return []
        }
        return store.syncedZones.sorted { $0.storageKey < $1.storageKey }.flatMap { zone in
            store.entries(in: zone).keys.sorted().filter { owes($0) }
        }
    }

    /// Whether `id`'s file here changed since agreed, by content or name, and its change may go; a failed one goes again
    /// only when `retrying`, as the engine does a passing failure.
    func owes(_ id: SyncRecordID, retrying: Bool = false) -> Bool {
        guard let store, let entry = store.entry(id), let digest = entry.digest, let base = store.base(id), let root = root(of: id),
              !isDetached(root), let workspace = placed(root)?.workspace, sync.isSyncable(workspace), !refused.contains(id),
              retrying || failedSends[id] != digest, store.tooLarge(id) != digest, held.records[id] == nil, newer[id] == nil else {
            return false
        }
        return digest != base.digest || ownerPath(of: entry, base: base) != base.path
    }

    /// The record to save for `id` as the file is now, or `nil` when it no longer differs from what's agreed. Its path is
    /// the agreed one, renamed as the file was here.
    func outgoingRecord(for id: SyncRecordID) -> SyncRecord? {
        removeStaged(for: id)
        sent[id] = nil
        guard owes(id, retrying: true), let store, var entry = store.entry(id), let base = store.base(id),
              let workspace = root(of: id).flatMap(placed)?.workspace, let folder = sync.registry.intactDirectory(for: workspace),
              !SyncFileWriter.isPastLink(entry.path, in: folder) else {
            return nil
        }
        guard !sync.isReplaced(entry, of: id, in: workspace) else {
            // It goes once the compare finds where its file is, as its place there says nothing of why it failed.
            failedSends[id] = nil
            sync.dirtyWorkspaces.insert(workspace)
            return nil
        }
        let url = folder.appendingPathComponent(entry.path)
        guard let current = WorkspaceScanner.item(at: url, path: entry.path), !current.isFolder, let size = current.size,
              size <= WorkspaceScanner.maximumBytes, let read = sync.outgoingReader.read(url, size: size, entry: entry, current: current),
              let path = ownerPath(of: entry, base: base) else {
            return nil
        }
        if entry.digest != read.digest || entry.size != size || entry.modified != current.modified {
            entry = .init(current, at: entry.path, digest: read.digest)
            store.setEntry(id, entry)
        }
        let sendsContent = read.digest != base.digest
        if !sendsContent, let staged = read.staged {
            try? FileManager.default.removeItem(at: staged)
        }
        guard sendsContent || path != base.path else {
            return nil
        }
        let file = SyncPayloads.File(
            path: path, digest: read.digest, size: size, editedOn: sync.sharingName, basedOn: base.digest, origin: base.origin,
            placedAt: path == base.path ? base.placedAt : nil, lastShare: base.lastShare
        )
        // Content left out keeps the server's (`CloudKitRecords.ckRecord`), as for a rename alone.
        var record = SyncRecord(id: id, type: .file, payload: SyncPayloads.encode(file), content: sendsContent ? read.content : nil)
        record.schemaVersion = SyncPayloads.sharedSchemaVersion
        record.editedAt = sync.now().addingTimeInterval(-sync.clockSkew)
        record.systemFields = base.systemFields
        record.parent = base.parent
        sent[id] = SharedSend(
            path: path, digest: read.digest, name: (entry.path as NSString).lastPathComponent, text: sendsContent ? read.text : nil,
            sendsContent: sendsContent, staged: sendsContent ? read.staged : nil
        )
        return record
    }

    /// The path `base` names in its owner's workspace, under the name the file has here when it was renamed here.
    func ownerPath(of entry: SyncBaseStore.Entry, base: SyncBaseStore.Base) -> String? {
        let name = (entry.path as NSString).lastPathComponent
        guard let path = base.path, let placedName = base.name, name != placedName else {
            return base.path
        }
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? name : folder + "/" + name
    }

    func handleSent(_ results: [SyncSendResult]) {
        guard let store else {
            return
        }
        let refetching = store.state.needsRefetch
        var conflicts: [SyncZone: [SyncRecord]] = [:]
        var conflicted: [SyncRecordID: (digest: String, tag: String?)] = [:]
        var sentAgain: [SyncRecordID] = []
        for result in results {
            guard let id = result.recordID, !leaveDeletions(sent: true).contains(id) else {
                leaveSent(result)
                continue
            }
            let outgoing = sent.removeValue(forKey: id)
            if let staged = outgoing?.staged {
                try? FileManager.default.removeItem(at: staged)
            }
            if case .conflict(_, let server) = result, server.content != nil {
                conflicts[id.zone, default: []].append(server)
                outgoing.map { conflicted[id] = ($0.digest, server.changeTag) }
            } else if handle(result, for: id, outgoing: outgoing, in: store) {
                sentAgain.append(id)
            }
        }
        // The owner's version, or another participant's, applies as a fetched one would, merging with this one's, and what
        // still differs goes again over it.
        for (zone, records) in conflicts.sorted(by: { $0.key.storageKey < $1.key.storageKey }) {
            apply(SyncFetchedZone(zone: zone, changed: records, deleted: []))
        }
        sentAgain += merged(conflicted)
        transport.enqueue(sentAgain.filter { owes($0) }.map { .save($0) })
        publishReceivedNotes()
        store.save()
        // What a result asked to fetch, as the owner's version over a refused change, comes now rather than with the next.
        if store.state.needsRefetch, !refetching {
            if sync.isSyncing {
                sync.syncAsked.asked = true
            } else {
                sync.transportWantsSync()
            }
        }
    }

    /// The conflicts whose server version applied, which go again over it; one skipped, as of a path a share can't hold
    /// here, would conflict again at every send, so it waits as a failure does.
    private func merged(_ conflicted: [SyncRecordID: (digest: String, tag: String?)]) -> [SyncRecordID] {
        var merged: [SyncRecordID] = []
        for (id, sent) in conflicted.sorted(by: { $0.key < $1.key }) {
            if store?.base(id)?.changeTag == sent.tag {
                merged.append(id)
            } else if held.records[id] == nil {
                failedSends[id] = sent.digest
            }
        }
        return merged
    }

    /// What one result means for what's agreed, but for a conflict whose server version came whole, which `handleSent`
    /// merges; whether what's here may differ still, and go again.
    private func handle(_ result: SyncSendResult, for id: SyncRecordID, outgoing: SharedSend?, in store: SyncBaseStore) -> Bool {
        switch result {
        case .saved(let record):
            if let outgoing {
                saved(record, as: outgoing, in: store)
            }
            return outgoing != nil
        case .permissionDenied:
            refuse(id)
        case .conflict, .missingOnServer, .zoneMissing:
            // A large file's server version can come without its content, and one gone from the share comes as gone: a
            // whole fetch brings either, and nothing is saved anew meanwhile.
            failedSends[id] = outgoing?.digest
            requestRefetch()
        case .tooLarge:
            if let digest = outgoing?.digest ?? store.entry(id)?.digest {
                store.setTooLarge(id, digest: digest)
            }
            let name = store.entry(id).map { ($0.path as NSString).lastPathComponent } ?? "A shared file"
            sync.report("“\(name)” is too large for iCloud, so your changes to it stay on this device.")
        case .failed(_, let message, _):
            failedSends[id] = outgoing?.digest
            if let outgoing {
                unconfirmed[id, default: []].append(UnconfirmedSave(path: outgoing.path, name: outgoing.name, digest: outgoing.digest))
            }
            sync.reportFailure(message)
        case .deleted, .zoneSaved, .zoneSaveFailed, .zoneDeleted:
            break
        }
        return false
    }

    private func saved(_ record: SyncRecord, as outgoing: SharedSend, in store: SyncBaseStore) {
        guard var base = store.base(record.id) else {
            return
        }
        store.noteEdit(record, digest: outgoing.digest, before: base, skew: sync.clockSkew, editor: .thisAccount)
        base.path = outgoing.path
        base.digest = outgoing.digest
        base.name = outgoing.name
        store.setBase(record.id, base.agreeing(with: record))
        failedSends[record.id] = nil
        unconfirmed[record.id] = nil
        if outgoing.sendsContent {
            store.setBaseContent(outgoing.text, for: record.id)
        }
    }

    /// The share no longer lets this account change the file, as once it was made view only: the owner's version comes
    /// again with a whole fetch, and the file here goes beside it as the person's own (`applyOverLocal`).
    private func refuse(_ id: SyncRecordID) {
        SyncLog.logger.notice("A shared note refused a change from this account")
        if isNew(id), let store {
            // Nothing of it reaches the share, so it stays this account's own.
            let workspace = root(of: id).flatMap(placed)?.workspace
            store.setEntry(id, nil)
            store.removeBase(id)
            claimsChanged(in: workspace.map { [$0] } ?? [])
            return
        }
        refused.insert(id)
        store?.forgetChangeTag(of: id)
        requestRefetch()
    }

    private func removeStaged(for id: SyncRecordID) {
        if let staged = sent[id]?.staged {
            try? FileManager.default.removeItem(at: staged)
        }
        sent[id]?.staged = nil
    }

    func removeAllStaged() {
        for staged in sent.values.compactMap(\.staged) {
            try? FileManager.default.removeItem(at: staged)
        }
        sent = [:]
    }
}
