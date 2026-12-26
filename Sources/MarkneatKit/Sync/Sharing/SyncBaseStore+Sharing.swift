import Foundation

/// What's kept of the notes in a share: the share, their latest edits, and where the links in them came from.
extension SyncBaseStore {
    func setShare(_ id: SyncRecordID, _ share: Share?) {
        changeRecords(in: id.zone) { $0.shares[id.name] = share }
    }

    /// Notes `record`, a version of a shared note, among its latest edits (`Edit.latest`) when it holds other content than
    /// `before`; or, as the first agreed in its share, in place of those of any share it was in before, with the last edit it carries.
    /// Only the note counts, not what it embeds. Any version of it, a rename too, gives its editor's name (`Records.names`).
    func noteEdit(_ record: SyncRecord, digest: String?, before: Base?, skew: TimeInterval, editor: SyncEditor? = nil) {
        let id = record.id
        let sharedAnew = before?.shareName != record.shareName
        guard record.shareName != nil else {
            return
        }
        let edit = Edit(record, skew: skew, editor: editor)
        if case .account(let account) = edit.editor, let name = edit.editedOn, zones[id.zone]?.names[account] != name {
            changeRecords(in: id.zone) { $0.names[account] = name }
        }
        guard digest != before?.digest || sharedAnew else {
            return
        }
        changeRecords(in: id.zone) { $0.edits[id.name] = Edit.latest((sharedAnew ? [] : $0.edits[id.name, default: []]) + [edit]) }
    }

    /// Where the links of `id`, a note that is or was shared, came from; `nil` when nothing is kept of them.
    func links(of id: SyncRecordID) -> KeptLinks? {
        zones[id.zone]?.links[id.name]
    }

    /// The notes in `zone` whose links are kept.
    func linkIDs(in zone: SyncZone) -> [SyncRecordID] {
        zones[zone]?.links.keys.map { SyncRecordID(zone: zone, name: $0) } ?? []
    }

    func setLinks(of id: SyncRecordID, _ links: KeptLinks) {
        changeRecords(in: id.zone) { $0.links[id.name] = links }
    }

    /// Has the links new when `id` is next read count as arrived (`KeptLinks.isUnread`).
    func leaveLinksUnread(of id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.links[id.name, default: KeptLinks()].isUnread = true }
    }

    /// The same for a note once it's back holding `digest`, under another record in `zone`.
    func leaveLinksUnread(holding digest: String, in zone: SyncZone) {
        changeRecords(in: zone) { $0.unreadNotes.insert(digest) }
    }

    /// Adds `files` to `Records.keptOut` of `zone`.
    func keepOut(_ files: [String: SharedLinks.File], in zone: SyncZone) {
        changeRecords(in: zone) { $0.keptOut.merge(files) { _, now in now } }
    }

    /// What the links of a note in `zone` start from.
    func newLinks(in zone: SyncZone) -> SharedLinks {
        SharedLinks(files: zones[zone]?.keptOut ?? [:])
    }

    /// A note's `SharedLinks` as saved.
    struct KeptLinks: Codable, Equatable {
        /// Encoded, and sealed as the note is while it's locked, as they're text taken from it. Empty when they were lost, or the note's file went.
        var data = Data()
        /// `SharedLinks.files`.
        var files: [String: SharedLinks.File] = [:]
        /// The files this person put where they are, on this Mac, since the links were last followed, by record name: once
        /// synced, nothing else tells one in the place of another from one sync put there.
        var placed: Set<String> = []
        /// The media someone else took from where they were meanwhile, or may have, by record name and by path
        /// (`SharedMedia.key`), as a link may not have been followed to the last one there: what's there next, as a screenshot
        /// pasted into another note, isn't what the links were for. By the folder the note was in then, as it may have moved
        /// there, or away, since the links were followed.
        var freed: [String: Set<String>] = [:]
        /// Whether the note may hold links that arrived without being noted, as in a version no key here could open: those
        /// new when it's next read count as arrived.
        var isUnread = true

        var isSealed: Bool {
            LockedNoteEnvelope.isLocked(data)
        }

        /// Whether files came or went since the links were last followed.
        var isBehind: Bool {
            !placed.isEmpty || !freed.isEmpty
        }
    }

    /// Adds the media among `ids` to the `KeptLinks.placed` of each note in `zone`.
    func notePlaced(_ ids: [SyncRecordID], in zone: SyncZone) {
        let files = ids.map(\.name).filter { name in
            zones[zone]?.entries[name].map { !$0.isFolder && SharedMedia.isMedia($0.path) } == true
        }
        if !files.isEmpty {
            changeLinks(in: zone) { _, kept in kept.placed.formUnion(files) }
        }
    }

    /// Adds the media among `ids`, in one zone, to the `KeptLinks.freed` of each note there: any may show one, which a locked
    /// one can't tell.
    func noteFreed(_ ids: [SyncRecordID]) {
        let freed = ids.flatMap { id in
            entry(id).map { SharedMedia.isMedia($0.path) ? [id.name, SharedMedia.key($0.path)] : [] } ?? []
        }
        if let zone = ids.first?.zone, !freed.isEmpty {
            changeLinks(in: zone) { note, kept in
                kept.freed[(note.path as NSString).deletingLastPathComponent, default: []].formUnion(freed)
            }
        }
    }

    /// Whether any note in `zone` is shared.
    func hasShare(in zone: SyncZone) -> Bool {
        zones[zone]?.bases.values.contains { $0.shareName != nil } == true
    }

    /// Changes what's kept of each note's links in `zone`, given its entry: with its file gone, all of them count as arrived anyway.
    private func changeLinks(in zone: SyncZone, _ change: (Entry, inout KeptLinks) -> Void) {
        guard zones[zone]?.links.isEmpty == false else {
            return
        }
        changeRecords(in: zone) { records in
            // Not `keys` itself, which has the first change copy them all.
            for note in Array(records.links.keys) {
                if let entry = records.entries[note] {
                    change(entry, &records.links[note, default: KeptLinks()])
                }
            }
        }
    }

    /// The links kept of `id`, with `KeptLinks.freed` settled, and the key that opened them; `nil` when there are none, or
    /// `keys` can't open them.
    func openLinks(of id: SyncRecordID, keys: NoteKeyring?) -> (links: SharedLinks, key: NoteKey?)? {
        guard let kept = links(of: id), let (data, key) = try? MarkdownFileStore.opened(kept.data, with: keys),
              var links = try? JSONDecoder().decode(SharedLinks.self, from: data) else {
            return nil
        }
        links.files = kept.files
        for (folder, freed) in kept.freed {
            links.leave(freed, in: folder)
        }
        return (links, key)
    }

    /// Keeps `links` of `id`, just followed, sealed with `key`, its note's while that's locked.
    func keep(_ links: SharedLinks, of id: SyncRecordID, isUnread: Bool, key: NoteKey?) {
        let encoded = try? JSONEncoder().encode(links)
        let data = encoded.flatMap { data in key == nil ? data : key.flatMap { try? LockedNoteEnvelope.seal(data, with: $0) } }
        setLinks(of: id, KeptLinks(data: data ?? Data(), files: links.files, isUnread: isUnread || data == nil))
    }

    /// Seals what's kept in the clear of `id`'s links once `note`, its bytes, is locked: with its key, or any in `keys` should
    /// none open it; dropped without one.
    func sealLinks(of id: SyncRecordID, as note: @autoclosure () -> Data?, keys: NoteKeyring?) {
        guard var kept = links(of: id), !kept.data.isEmpty, !kept.isSealed else {
            return
        }
        let own = note().flatMap { try? MarkdownFileStore.opened($0, with: keys).key }
        if let key = own ?? keys?.all.first, let sealed = try? LockedNoteEnvelope.seal(kept.data, with: key) {
            kept.data = sealed
        } else {
            kept.data = Data()
            kept.isUnread = true
        }
        setLinks(of: id, kept)
    }
}

extension SyncBaseStore.Records {
    /// Follows the file of the note `name` as it goes, or changes to `entry`. Gone, it may be locked anywhere since, so
    /// nothing kept holds its text; but while its share lasts, it can be back under the same record.
    mutating func linksFollow(_ name: String, to entry: SyncBaseStore.Entry?) {
        if let entry {
            if entries[name] == nil, links[name] == nil, entry.digest.map(unreadNotes.contains) == true {
                links[name] = .init()
            }
        } else if bases[name]?.shareName != nil || bases[name]?.parent != nil {
            links[name]?.data = Data()
        } else {
            linksGo(name)
        }
    }

    /// Drops the links of the note `name`, but for what must hold should it be back: that gives it another record, which
    /// nothing sure ties to this one.
    mutating func linksGo(_ name: String) {
        guard let kept = links.removeValue(forKey: name) else {
            return
        }
        keptOut.merge(kept.files.filter { !$0.value.joins }) { _, now in now }
        if kept.isUnread, let digest = entries[name]?.digest ?? bases[name]?.digest {
            unreadNotes.insert(digest)
        }
    }
}
