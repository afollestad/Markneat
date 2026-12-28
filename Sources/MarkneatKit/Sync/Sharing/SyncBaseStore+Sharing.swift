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

    /// The share `id`, a note with a record of its own only now, was in as another's: a copy of a shared one. Nothing says
    /// which.
    func earlierShare(of id: SyncRecordID) -> String? {
        links(of: id) != nil && !isOffered(id) ? Self.earlierShareName : nil
    }

    static let earlierShareName = "Share-earlier"

    /// The notes in `zone` whose links are kept.
    func linkIDs(in zone: SyncZone) -> [SyncRecordID] {
        zones[zone]?.links.keys.map { SyncRecordID(zone: zone, name: $0) } ?? []
    }

    func setLinks(of id: SyncRecordID, _ links: KeptLinks) {
        changeRecords(in: id.zone) { $0.links[id.name] = links }
    }

    /// Has the links of `id`, a note never shared, kept anew for a share about to be offered (`Records.offered`).
    func offerLinks(of id: SyncRecordID) {
        dropOfferedLinks(of: id)
        if links(of: id) == nil {
            changeRecords(in: id.zone) { $0.offered.insert(id.name) }
        }
    }

    /// Drops the links of `id` if they were kept only for a share offered here.
    func dropOfferedLinks(of id: SyncRecordID) {
        if isOffered(id) {
            changeRecords(in: id.zone) { records in
                records.links[id.name] = nil
                records.offered.remove(id.name)
            }
        }
    }

    func isOffered(_ id: SyncRecordID) -> Bool {
        zones[id.zone]?.offered.contains(id.name) == true
    }

    /// The share offered for `id` was made, so its links stay.
    func keepOfferedLinks(of id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.offered.remove(id.name) }
    }

    /// What to name the next share of `id`: as the last one tried here, which may be there after all.
    func newShareName(of id: SyncRecordID) -> String {
        zones[id.zone]?.newShares[id.name] ?? "Share-\(UUID().uuidString)"
    }

    func noteSharing(_ id: SyncRecordID, as name: String) {
        changeRecords(in: id.zone) { $0.newShares[id.name] = name }
    }

    /// Forgets which links of `id`, shared again by another device, are this person's, as one added since its last share ended
    /// may be anyone's now. Someone else's stay so, and what stays out for good does.
    func forgetOwnLinks(of id: SyncRecordID, keys: NoteKeyring?) {
        guard let kept = links(of: id) else {
            return
        }
        let files = kept.files.filter { !$0.value.joins }
        guard let (opened, key) = openLinks(of: id, keys: keys) else {
            setLinks(of: id, KeptLinks(files: files))
            return
        }
        var links = opened
        links.origins = links.origins.filter { $0.value == .arrived }
        links.leads = links.leads.filter { links.origins[$0.key] != nil }
        links.files = files
        keep(links, of: id, isUnread: kept.isUnread, key: key)
    }

    /// Whether `share`, new to `id`, was made here (`Records.newShares`).
    func madeShare(_ share: String?, of id: SyncRecordID) -> Bool {
        share != nil && zones[id.zone]?.newShares[id.name] == share
    }

    /// Has the links new when `id` is next read count as arrived (`KeptLinks.isUnread`).
    func leaveLinksUnread(of id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.links[id.name, default: KeptLinks()].isUnread = true }
    }

    /// The same for a note once it's back holding `digest`, under another record in `zone`; but for the links kept of
    /// `original`, the note a copy holding it is kept beside.
    func leaveLinksUnread(holding digest: String, in zone: SyncZone, copyOf original: SyncRecordID? = nil) {
        changeRecords(in: zone) { records in
            records.unreadNotes.insert(digest)
            records.copies[digest] = original?.name
        }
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
        /// The media sync put where they are since then, by record name, with the file name each came with. One still under it
        /// isn't one this person put where a link leads, though it's `placed` too, as once its folder was renamed.
        var brought: [String: String] = [:]
        /// The media someone else took from where they were meanwhile, or may have, by record name and by path
        /// (`SharedMedia.key`), as a link may not have been followed to the last one there: what's there next, as a screenshot
        /// pasted into another note, isn't what the links were for. By the folder the note was in then, as it may have moved
        /// there, or away, since the links were followed.
        var freed: [String: Set<String>] = [:]
        /// Whether the note changed folder since then, perhaps to another of the same name.
        var hasMoved = false
        /// Whether the note may hold links that arrived without being noted, as in a version no key here could open: those
        /// new when it's next read count as arrived.
        var isUnread = true

        var isSealed: Bool {
            LockedNoteEnvelope.isLocked(data)
        }

        /// Whether files came or went, or the note moved, since the links were last followed.
        var isBehind: Bool {
            !placed.isEmpty || !brought.isEmpty || !freed.isEmpty || hasMoved
        }

        /// Whether this person put the file `name`, now at `path`, where the note's link leads since then, rather than moving
        /// the note beside it.
        func isPlaced(_ name: String, at path: String) -> Bool {
            placed.contains(name) && brought[name] != Self.fileName(path) && !hasMoved
        }

        static func fileName(_ path: String) -> String {
            SharedMedia.key((path as NSString).lastPathComponent)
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

    /// Adds `id`, which sync puts at `path` in the place of another file, to its zone's `Records.swapped`.
    func noteTookPlace(_ id: SyncRecordID, at path: String) {
        if SharedMedia.isMedia(path) {
            changeRecords(in: id.zone) { $0.swapped[id.name] = [] }
        }
    }

    /// Adds `id`, which sync put where it is, to the `KeptLinks.brought` of each note in its zone.
    func noteBrought(_ id: SyncRecordID) {
        if let path = entry(id)?.path, SharedMedia.isMedia(path) {
            changeLinks(in: id.zone) { _, kept in kept.brought[id.name] = KeptLinks.fileName(path) }
        }
    }

    /// Notes in the `Records.swapped` of `zone` that the links of `notes` were followed since `names` were read from it, which
    /// go once those of `all` its notes were.
    func settleSwapped(_ names: Set<String>, in zone: SyncZone, followed notes: Set<String>, all: Bool) {
        var swapped = zones[zone]?.swapped ?? [:]
        for name in names {
            swapped[name] = all ? nil : swapped[name]?.union(notes)
        }
        if let before = zones[zone]?.swapped, swapped != before {
            changeRecords(in: zone) { $0.swapped = swapped }
        }
    }

    /// The `Records.swapped` of `zone` that the links of `note` weren't followed since; of any, with none given.
    func swapped(in zone: SyncZone, since note: SyncRecordID? = nil) -> Set<String> {
        Set((zones[zone]?.swapped ?? [:]).filter { swapped in note.map { !swapped.value.contains($0.name) } ?? true }.keys)
    }

    /// Adds the media among `ids`, in one zone, to the `KeptLinks.freed` of each note there: any may show one, which a locked
    /// one can't tell.
    func noteFreed(_ ids: [SyncRecordID]) {
        let freed = ids.flatMap { id in
            entry(id).map { SharedMedia.isMedia($0.path) ? [id.name, SharedMedia.key($0.path)] : [] } ?? []
        }
        if let zone = ids.first?.zone, !freed.isEmpty {
            // Nobody else had a note whose first share is only offered.
            changeLinks(in: zone, isOffered: false) { note, kept in
                kept.freed[(note.path as NSString).deletingLastPathComponent, default: []].formUnion(freed)
            }
        }
    }

    /// Whether any note in `zone` is shared.
    func hasShare(in zone: SyncZone) -> Bool {
        zones[zone].map { records in
            records.bases.values.contains { $0.shareName != nil } || records.newer.values.contains { $0.shareName != nil }
        } == true
    }

    /// Changes what's kept of each note's links in `zone`, given its entry: with its file gone, all of them count as arrived anyway.
    private func changeLinks(in zone: SyncZone, isOffered: Bool = true, _ change: (Entry, inout KeptLinks) -> Void) {
        guard zones[zone]?.links.isEmpty == false else {
            return
        }
        changeRecords(in: zone) { records in
            // Not `keys` itself, which has the first change copy them all.
            for note in Array(records.links.keys) {
                if let entry = records.entries[note], isOffered || !records.offered.contains(note) {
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
        if var kept = links(of: id), kept.seal(as: note(), keys: keys) {
            setLinks(of: id, kept)
        }
    }
}

extension SyncBaseStore.Records {
    /// Follows the file of the note `name` as it goes, or changes to `entry`. Gone, it may be locked anywhere since, so
    /// nothing kept holds its text; but while its share lasts, it can be back under the same record.
    mutating func linksFollow(_ name: String, to entry: SyncBaseStore.Entry?) {
        if let entry {
            if !travelled.isEmpty, !entry.isFolder, let arrived = travelled.removeValue(forKey: entry.path.lowercased()) {
                linksTravelled(arrived, to: name)
            }
            if entries[name] == nil, links[name] == nil, let digest = entry.digest, unreadNotes.contains(digest) {
                // The original may no longer know theirs: any it doesn't count as arrived.
                links[name] = copies[digest].flatMap { links[$0] } ?? .init()
                links[name]?.isUnread = true
            }
            let folders = [entries[name], entry].compactMap { ($0?.path as NSString?)?.deletingLastPathComponent }
            if folders.count == 2, folders[0] != folders[1] {
                links[name]?.hasMoved = true
            }
        } else if bases[name]?.shareName != nil || bases[name]?.parent != nil {
            links[name]?.data = Data()
        } else {
            linksGo(name)
        }
    }

    /// Has `arrived`, what was kept of the note `name` where it was, stand for its links, unless some are kept here.
    mutating func linksTravelled(_ arrived: SyncBaseStore.KeptLinks, to name: String) {
        if links[name]?.data.isEmpty != false {
            links[name] = arrived
            offered.remove(name)
        }
    }

    /// Drops the links of the note `name`, but for what must hold should it be back: that gives it another record, which
    /// nothing sure ties to this one. Only offered, it was in no share, so nobody else linked anything in it.
    mutating func linksGo(_ name: String) {
        let wasOffered = offered.remove(name) != nil
        newShares[name] = nil
        let digest = entries[name]?.digest ?? bases[name]?.digest
        guard let kept = links.removeValue(forKey: name), !wasOffered else {
            return
        }
        // One whose links count as arrived anyway, should it be back, needs no other note to go without its files.
        guard digest.map(unreadNotes.contains) != true else {
            return
        }
        keptOut.merge(kept.files.filter { !$0.value.joins }) { _, now in now }
        if kept.isUnread, let digest {
            unreadNotes.insert(digest)
        }
    }
}

extension SyncBaseStore.KeptLinks {
    /// `SyncBaseStore.sealLinks(of:as:keys:)`; `false` with nothing in the clear.
    mutating func seal(as note: @autoclosure () -> Data?, keys: NoteKeyring?) -> Bool {
        guard !data.isEmpty, !isSealed else {
            return false
        }
        let own = note().flatMap { try? MarkdownFileStore.opened($0, with: keys).key }
        if let key = own ?? keys?.all.first, let sealed = try? LockedNoteEnvelope.seal(data, with: key) {
            data = sealed
        } else {
            data = Data()
            isUnread = true
        }
        return true
    }

    /// One from before `brought` and `hasMoved` were kept reads without them, as a key missing fails the whole zone's file.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        data = try container.decode(Data.self, forKey: .data)
        files = try container.decode([String: SharedLinks.File].self, forKey: .files)
        placed = try container.decode(Set<String>.self, forKey: .placed)
        brought = try container.decodeIfPresent([String: String].self, forKey: .brought) ?? [:]
        freed = try container.decode([String: Set<String>].self, forKey: .freed)
        hasMoved = try container.decodeIfPresent(Bool.self, forKey: .hasMoved) ?? false
        isUnread = try container.decode(Bool.self, forKey: .isUnread)
    }
}
