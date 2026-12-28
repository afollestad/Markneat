import Foundation

extension WorkspaceSync {
    /// Notes the links of `place`, `record`'s version, when it's of a note in a share: called before it's written here, as
    /// nothing after tells its links from those added here.
    func linksArrived(in place: FilePlacement, from record: SyncRecord) {
        guard let store else {
            return
        }
        let (id, root, before) = (place.id, place.files.root, store.base(place.id))
        if record.modifiedBy != .thisAccount, before.map({ $0.path != place.agreed.path }) == true {
            store.noteFreed([id])
        }
        if before == nil, place.agreed.lastShare == SyncBaseStore.earlierShareName, let digest = place.agreed.digest {
            store.leaveLinksUnread(holding: digest, in: id.zone)
        }
        let isShareNew = place.agreed.share(after: before).map { $0 != before?.lastShare } == true
        let isSharedAnew = shareArrived(in: place, after: before, store: store)
        if LockedNoteEnvelope.isLocked(place.incoming) {
            store.sealLinks(of: id, as: place.incoming, keys: keys)
        }
        guard !store.isOffered(id) else {
            return
        }
        let (kept, wasInShare) = (store.links(of: id), before.map { Self.isNoteInShare($0, at: place.target) } == true)
        let isByThisAccount = record.modifiedBy == .thisAccount
        let isOwn = isByThisAccount && before.map { Self.follows(place, $0) } == true && kept?.isUnread != true
        // Someone else may point this person's link at another file, which is no rename.
        let renames = isOwn && kept != nil ? renames(in: place) : nil
        // Out of any share, only this account's devices change it, or save what others did while it was in one.
        let isAnothers = !isByThisAccount && MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: place.target))
        guard wasInShare || Self.isNoteInShare(place.agreed, at: place.target) || isShareNew || isAnothers || renames != nil,
              kept == nil || isSharedAnew || before?.digest != place.agreed.digest else {
            return
        }
        // What the versions before it brought is unknown.
        guard kept != nil || !wasInShare else {
            store.leaveLinksUnread(of: id)
            return
        }
        // Now, or a crash once the version is written has its links read as added here.
        defer { store.save() }
        guard let arriving = SharedMedia.links(in: place.incoming, at: place.target, in: root, keys: keys),
              var (links, key) = kept == nil ? (store.newLinks(in: id.zone), nil) : store.openLinks(of: id, keys: keys) else {
            store.leaveLinksUnread(of: id)
            return
        }
        let changes = links.take(arriving: arriving.links, isOwn: isOwn, renames: renames ?? LinkRenames())
        // Now, not at the next compare: the share may be over by then, or the file renamed.
        let note = SharedMedia.Note(id: id, path: place.target, digest: place.agreed.digest ?? "")
        noteFiles(in: &links, of: LinkReading(note: note, links: arriving.links, changes: changes), root: root, files: linkableFiles(in: id.zone))
        key = arriving.key ?? key
        // Locked here before the version came, the note keeps nothing in the clear.
        let isLockedHere = store.entry(id).map { MarkdownFileStore.isLocked(root.appendingPathComponent($0.path)) } == true
        if key == nil, isLockedHere {
            store.leaveLinksUnread(of: id)
        } else {
            store.keep(links, of: id, isUnread: kept?.isUnread ?? false, key: key)
            // The text here may stay as it was read, as when theirs goes beside it.
            sharedMedia[id]?.origins = links
        }
    }

    /// Has what's kept of the links of `place` hold in a share this device didn't make, which may bring someone else's, ones
    /// first added here included. Returns whether they're to be noted again, whatever the version holds.
    private func shareArrived(in place: FilePlacement, after before: SyncBaseStore.Base?, store: SyncBaseStore) -> Bool {
        let (id, share) = (place.id, place.agreed.share(after: before))
        guard !store.madeShare(share, of: id) else {
            store.keepOfferedLinks(of: id)
            return false
        }
        // One that came and went before this device heard of it too.
        let isShared = share != nil && before?.lastShare != share
        if store.isOffered(id), isShared || place.isOthers || Self.isNoteInShare(place.agreed, at: place.target) {
            store.dropOfferedLinks(of: id)
        } else if isShared {
            store.forgetOwnLinks(of: id, keys: keys)
        } else {
            return false
        }
        if isShared {
            // What an attempt here would have left out says nothing of that share.
            sharingAttempts[id] = nil
        }
        // Read again by the next compare, or a link just added here would go unnoticed.
        sharedMedia[id] = nil
        return isShared
    }

    /// Notes `deleted`, about to go, as freed (`KeptLinks.freed`): another of this account's devices deleted them, or someone
    /// else did, which nothing tells while the zone has a share, or gets one in the same fetch (`arriving`).
    func filesDeleted(_ deleted: [SyncRecordID], arriving: [SyncRecord]) {
        guard let store, let zone = deleted.first?.zone else {
            return
        }
        // Whatever `parent` each had here: it may have gone into a share since.
        if arriving.contains(where: { $0.shareName != nil }) || store.hasShare(in: zone) {
            store.noteFreed(deleted)
        }
    }

    /// What `place`'s version did to the links of the one agreed before it; `nil` when it changed more, or nothing's kept
    /// of that one's text.
    private func renames(in place: FilePlacement) -> LinkRenames? {
        let versions = [store?.baseContent(place.id), place.incoming].map { version in
            version.flatMap { $0.count <= SyncFileReader.mergeLimit ? try? TextDecoder.decode($0).utf8 : nil }
        }
        guard let before = versions[0], let now = versions[1] else {
            return nil
        }
        return LinkRenames(ifOnlyLinksChangedFrom: before, to: now)
    }

    private static func folder(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    /// Whether `place`'s version is based on `base`, so nobody else's came between: one merged with theirs is based on that.
    /// Sharing a note, or ending that, saves another person's version again with what they based it on.
    private static func follows(_ place: FilePlacement, _ base: SyncBaseStore.Base) -> Bool {
        let isSharedAlike = base.shareName == place.agreed.shareName && base.parent == place.agreed.parent
            && base.lastShare == place.agreed.share(after: base)
        return base.digest == place.agreed.digest || isSharedAlike && base.digest == place.basedOn
    }

    /// Whether `base` is of a note in a share: its own, or, put there by someone else, another's.
    private static func isNoteInShare(_ base: SyncBaseStore.Base, at path: String) -> Bool {
        base.shareName != nil || base.parent != nil && MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: path))
    }

    /// Reads `notes`, in `zone`'s folder `root`, and tells their links apart. `false` when sync moved to another account's
    /// store meanwhile.
    func readLinks(
        of notes: [SharedMedia.Note], in zone: SyncZone, root: URL, keys: NoteKeyring?, sharing: SharedLinks.Sharing = .none
    ) async -> Bool {
        let store = store
        let read = notes.isEmpty ? [:] : await SharedMedia.read(notes, in: root, keys: keys)
        guard let store, self.store === store else {
            return false
        }
        sharedMedia.merge(read) { _, new in new }
        let files = read.isEmpty ? LinkableFiles() : linkableFiles(in: zone)
        // One another version was written over since is read again by the compare that asks for (`sharedNoteArrived`).
        for media in read.values where media.read == note(media.read.id) {
            tellApart(media, in: root, files: files, keys: keys, sharing: sharing)
        }
        return true
    }

    /// Tells apart the links of `media`'s note. One not seen before was added here, since `linksArrived` noted those of
    /// each version sync wrote; and as its first share begins, so was every link in it.
    private func tellApart(_ media: SharedMedia, in root: URL, files: LinkableFiles, keys: NoteKeyring?, sharing: SharedLinks.Sharing) {
        let id = media.read.id
        let key = media.lock.flatMap { keys?.key(for: $0) }
        guard let store, media.lock == nil || key != nil else {
            return
        }
        let kept = store.links(of: id)
        let before = store.openLinks(of: id, keys: keys)?.links
        let isUnread = kept.map { $0.isUnread || before == nil } ?? (sharing == .none)
        var links = before ?? kept.map { SharedLinks(files: $0.files) } ?? store.newLinks(in: id.zone)
        let renames = rewrites?.takeLinkRenames(of: root.appendingPathComponent(media.read.path), asOf: media.text) ?? LinkRenames()
        let changes = links.follow(media.links, isUnread: isUnread, sharing: sharing, renames: renames)
        let reading = LinkReading(note: media.read, links: media.links, changes: changes, sharing: sharing)
        noteFiles(in: &links, of: reading, root: root, files: files)
        links.folder = Self.folder(of: media.read.path)
        if before == nil {
            // Nothing says which link let these in.
            links.files = links.files.filter { !$0.value.joins || links.leads.values.contains($0.key) }
        }
        sharedMedia[id]?.origins = links
        let isSealedAlike = kept.map { (try? LockedNoteEnvelope.parameters(of: $0.data)) == media.lock } ?? false
        if links != before || isUnread || !isSealedAlike {
            store.keep(links, of: id, isUnread: false, key: key)
        }
    }

    /// Notes the files that `notes`' links lead to now, as one can come after the note, or a link by another name. A locked
    /// note's wait for its key, as what's kept of them can't be sealed without it.
    func noteLinkedFiles(of notes: [SharedMedia.Note], in zone: SyncZone, root: URL) {
        guard let store else {
            return
        }
        let told = notes.compactMap { sharedMedia[$0.id] }.filter { media in
            guard let links = media.origins, media.read == note(media.read.id), let kept = store.links(of: media.read.id), !kept.isUnread,
                  media.lock.map({ keys?.key(for: $0) != nil }) ?? true else {
                return false
            }
            return kept.isBehind || !links.files.isEmpty || media.links.contains(where: \.isShown)
        }
        let files = told.isEmpty ? LinkableFiles() : linkableFiles(in: zone)
        for media in told {
            guard let kept = store.links(of: media.read.id),
                  var links = kept.freed.isEmpty ? media.origins : store.openLinks(of: media.read.id, keys: keys)?.links else {
                continue
            }
            noteFiles(in: &links, of: LinkReading(note: media.read, links: media.links), root: root, files: files)
            if links != media.origins || kept.isBehind {
                sharedMedia[media.read.id]?.origins = links
                store.keep(links, of: media.read.id, isUnread: false, key: media.lock.flatMap { keys?.key(for: $0) })
            }
        }
    }

    /// Settles whether the files the links of `reading` show may join the note's share: by a link added on another device, only
    /// those in it, or put here in the place of one it led to.
    private func noteFiles(
        in links: inout SharedLinks,
        of reading: LinkReading,
        root: URL,
        files: LinkableFiles
    ) {
        guard let store else {
            return
        }
        let (id, folder) = (reading.note.id, Self.folder(of: reading.note.path))
        let kept = store.links(of: id) ?? .init(isUnread: false)
        for record in links.files.keys {
            files.entries[record].map { links.files[record]?.digest = $0.digest }
        }
        let isMoved = links.isMoved(to: folder)
        let records = records(reading.links.filter(\.isShown), in: root, files: files)
        // Someone else's last, or one that leads to the same new file as this person's would keep it out.
        let theirs = Set(links.origins.filter { $0.value == .arrived }.keys)
        for name in records.keys.filter({ !theirs.contains($0) }).sorted() + theirs.sorted() {
            guard let record = records[name], let entry = files.entries[record], let digest = entry.digest else {
                continue
            }
            let isGone = { (record: String) in files.entries[record] == nil }
            // Back from the Trash under another record, or a copy Markneat made for the link, a file stands as the one before it.
            let former = links.leads[name].flatMap { former in
                let isCopied = isMoved || reading.changes.rewritten.contains(name)
                return links.files[former].flatMap { $0.digest == digest && (isCopied || isGone(former)) ? $0.joins : nil }
            }
            let settled = links.files[record]?.joins ?? former
            // Left out before, it may be another device's own, put in the share just after its link came.
            let isIn = store.base(SyncRecordID(zone: id.zone, name: record))?.parent == id.name
            // In the place of another, a file is this Mac's to bring in only when this person put it there here, not sync.
            let isSwapped = store.swapped(in: id.zone, since: id).contains(record)
            let isAnother = switch store.isOffered(id) && reading.sharing == .none ? .synced : reading.sharing {
            case .none: links.leads[name].map { $0 != record } ?? isSwapped
            case .begins: false
            // One this account's other device put there once the one before it went counts as what the person shares, as does
            // the same picture.
            case .synced: links.leads[name].map { files.entries[$0].map { $0.digest != digest } ?? false } ?? isSwapped
            }
            if isAnother, [.here, .elsewhere].contains(links.origins[name]) {
                let isPlaced = kept.isPlaced(record, at: entry.path) && !isSwapped && !isMoved
                // Someone else may have written this person's link anew in a version not read yet.
                links.origins[name] = kept.isUnread && !isIn ? .arrived : isPlaced ? .here : .elsewhere
            }
            // What was left out may be a move's copy, maybe from before the links were first followed; or back from the Trash,
            // unless this person just added it.
            let isLeftOut = settled == nil && links.files.contains { former, file in
                file == .init(joins: false, digest: digest)
                    && (links.folder != folder || !reading.changes.added.contains(name) && isGone(former))
            }
            let known = settled ?? (isLeftOut ? false : nil)
            let joins: Bool? = switch links.origins[name] {
            case _ where isIn: true
            case .arrived: known ?? false
            case .here: known ?? true
            case .elsewhere, .mention, nil: known
            }
            links.files[record] = joins.map { .init(joins: $0, digest: digest) }
            if joins == false {
                links.origins[name] = .arrived
            }
        }
        links.lead(links.leads.merging(records) { _, now in now })
    }

    /// What of `media`'s note a new share of it goes without: what other people named, or may have, while it was shared, or
    /// in a note that went since; and what sync keeps no record of, as a hidden file, which a note back from the Trash may
    /// show by someone else's link.
    func leftOut(of media: SharedMedia, in root: URL) -> AssetAwareMover.LeftOut {
        guard let links = media.origins else {
            return .init()
        }
        let files = linkableFiles(in: media.read.id.zone)
        let records = records(media.links, in: root, files: files)
        let names = links.origins.filter { name, origin in
            // Elsewhere, as its share begins, is one sync put another file under meanwhile (`SharedLinks.Sharing.synced`).
            [.arrived, .elsewhere].contains(origin) && records[name].flatMap { links.files[$0]?.joins } != true
        }
        let unrecorded = media.links.filter { $0.isShown && records[$0.name] == nil }.map(\.name)
        let paths = links.files.filter { !$0.value.joins }.keys.compactMap { files.entries[$0]?.path }
        return .init(links: Set(names.keys).union(unrecorded), files: Set(paths.map { WorkspacePaths.url(of: $0, in: root) }))
    }

    /// Has any note's first share in `zone` leave out the files `links`, another person's, show: the note they're in may be
    /// back from the Trash holding anything.
    func keepOut(_ links: Set<SharedMedia.Link>, in zone: SyncZone, root: URL) {
        let shown = links.filter(\.isShown)
        guard let store, !shown.isEmpty else {
            return
        }
        let files = records(shown, in: root, files: linkableFiles(in: zone)).values.map { ($0, SharedLinks.File(joins: false)) }
        store.keepOut(Dictionary(files) { first, _ in first }, in: zone)
    }

    /// The file records `links` lead to, by link name: found by the file each opens, as the file system matches more
    /// spellings of its name than `SharedMedia.key` does.
    private func records(_ links: Set<SharedMedia.Link>, in root: URL, files: LinkableFiles) -> [String: String] {
        var records: [String: String] = [:]
        for link in links {
            if let path = link.path, let node = AssetAwareMover.FileNode(of: root.appendingPathComponent(path)) {
                records[link.name] = files.names[node.number]
            }
        }
        return records
    }

    /// The files in `zone`'s folder: this account's, and those of notes other people share with it.
    private func linkableFiles(in zone: SyncZone) -> LinkableFiles {
        LinkableFiles(own: store?.entries(in: zone) ?? [:], claimed: claims(in: zone) ?? [:])
    }
}

/// The files a note's links can lead to. One of another person's share never joins one of this account's, but a copy of it
/// can (`AssetAwareMover.copyForSharing`), so what's settled of it is kept as of any other.
private struct LinkableFiles {
    /// By record name.
    private(set) var entries: [String: SyncBaseStore.Entry] = [:]
    /// Record names by their files' identifiers (`SyncBaseStore.Entry.fileID`).
    private(set) var names: [UInt64: String] = [:]

    init() {}

    init(own: [SyncRecordID: SyncBaseStore.Entry], claimed: [SyncRecordID: SyncBaseStore.Entry]) {
        for (id, entry) in Array(claimed) + Array(own) where !entry.isFolder {
            entries[id.name] = entry
            entry.fileID.map { names[$0] = id.name }
        }
    }
}

/// The links of a note as read.
private struct LinkReading {
    let note: SharedMedia.Note
    let links: Set<SharedMedia.Link>
    /// None once they were followed as they are.
    var changes = SharedLinks.Changes()
    var sharing = SharedLinks.Sharing.none
}
