import Foundation

/// Matches what a workspace's folder holds to the records syncing it, so a rename or move keeps its record, and with
/// it its history on every Mac: a file in a share by the file it is (`followShared`); then by path, ignoring case as the
/// volume does; then an item that moved, by its file identifier; then, `byContent`, a file copied and deleted, as `git`
/// moves one, by its content. What's left over is new (`unmatched`), and every entry nothing matched is gone (`vanished`).
struct SyncItemMatcher {
    private(set) var matched: [SyncRecordID: ScannedItem] = [:]
    private(set) var vanished: [SyncRecordID: SyncBaseStore.Entry]
    private(set) var unmatched: [ScannedItem] = []
    /// Shared entries whose own file is gone, or can't be told from a copy of it, and whose place another took.
    private(set) var replaced: Set<SyncRecordID> = []

    /// `shared`: the entries in a share, each with its note. `agreed`: those the server has. `others`: entries matched elsewhere, whose files
    /// aren't those of `entries` either. `listing`: everything the folder holds, when `items` leaves some out. `kept`:
    /// where the file with an identifier still is on the disk, as in the Trash.
    init(
        items: [ScannedItem], entries: [SyncRecordID: SyncBaseStore.Entry], shared: [SyncRecordID: SyncRecordID] = [:],
        agreed: Set<SyncRecordID> = [], others: [SyncRecordID: SyncBaseStore.Entry] = [:], listing: [ScannedItem]? = nil, byContent: Bool = true,
        kept: @escaping (UInt64) -> String? = { _ in nil }
    ) {
        vanished = entries.filter { $0.key.name != SyncRecordID.workspaceName }
        let own = OwnItems(items, listing: listing ?? items, entries: vanished.merging(others) { first, _ in first }, kept: kept)
        matchPaths(followShared(shared, in: items, listing: listing ?? items, own: own, agreed: agreed))
        matchFileIDs()
        if byContent {
            // Not a copy the person made of a shared note they then trashed: a tool that renames one removes the old file, or
            // puts it by.
            matchDigests { id, entry in
                shared[id] != nil && entry.fileID.flatMap(kept).map { !Self.isBackup($0, of: entry.path) } == true
            }
        }
    }

    /// Matches each file in a share to its own, wherever it went, and returns the other items: by path, a private note given
    /// its name since would go to the people it's shared with. A private file's place matters to no one else, and one that
    /// follows its file as two folders swap names would go beside the other.
    private mutating func followShared(
        _ shared: [SyncRecordID: SyncRecordID], in items: [ScannedItem], listing: [ScannedItem], own: OwnItems, agreed: Set<SyncRecordID>
    ) -> [ScannedItem] {
        let files = vanished.filter { shared[$0.key] != nil && !$0.value.isFolder }.sorted { $0.key < $1.key }
        guard !files.isEmpty else {
            return items
        }
        // A place another sync's file holds is taken too.
        let byPath = Dictionary(listing.map { ($0.path.lowercased(), $0) }) { first, _ in first }
        var followed: Set<String> = []
        for (id, entry) in files {
            let place = byPath[entry.path.lowercased()]
            // One the server hasn't got may be a file an app made in passing as it saved, going by its name.
            let isPassing = { (owner: OwnItems.Owner) in !agreed.contains(owner.id) && Self.isBackup(owner.path, of: entry.path) }
            let isTaken = place.flatMap(own.owner).map { $0.id != id && !isPassing($0) } ?? false
            if let item = own.item(of: entry) {
                if !followed.contains(item.path), place == nil || place == item || isTaken || !Self.isBackup(item.path, of: entry.path) {
                    followed.insert(item.path)
                    take(id, item)
                }
            } else if isTaken || entry.isMadeAnew(place) || own.isUncertain(entry, at: place, isBackup: { Self.isBackup($0, of: entry.path) })
                || own.isAnothersWrittenAnew(place, for: entry, isOther: { shared[$0.id] != shared[id] && !isPassing($0) })
                || own.isKept(entry, awayFrom: place, isBackup: { Self.isBackup($0, of: entry.path) })
                || own.mayBeAnothers(place, than: id, isPassing: isPassing) {
                replaced.insert(id)
            }
        }
        return items.filter { !followed.contains($0.path) }
    }

    /// Whether an editor may have renamed the original aside as it saved, as to `Plan.md~`, or an app that syncs the folder
    /// to one of its own, as `.stversions`: the new file is the note.
    static func isBackup(_ path: String, of original: String) -> Bool {
        let isPutBy = (path as NSString).deletingLastPathComponent.split(separator: "/").contains { folder in
            folder.hasPrefix(".") && ![".trash", ".trashes"].contains(folder.lowercased())
        }
        return isPutBy || path.hasSuffix("~") || (path as NSString).pathExtension.lowercased() != (original as NSString).pathExtension.lowercased()
    }

    private mutating func matchPaths(_ items: [ScannedItem]) {
        var byPath: [String: SyncRecordID] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key < $1.key }) where byPath[entry.path.lowercased()] == nil && !replaced.contains(id) {
            byPath[entry.path.lowercased()] = id
        }
        for item in items {
            if let id = byPath[item.path.lowercased()], vanished[id]?.isFolder == item.isFolder {
                take(id, item)
                byPath[item.path.lowercased()] = nil
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func matchFileIDs() {
        var byFileID: [UInt64: SyncRecordID] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key < $1.key }) {
            if let fileID = entry.fileID {
                byFileID[fileID] = id
            }
        }
        let candidates = unmatched
        unmatched = []
        for item in candidates {
            if let fileID = item.fileID, let id = byFileID[fileID], vanished[id]?.isFolder == item.isFolder {
                take(id, item)
                byFileID[fileID] = nil
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func matchDigests(besides isTrashed: (SyncRecordID, SyncBaseStore.Entry) -> Bool) {
        var byDigest: [String: [SyncRecordID]] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key > $1.key }) where !entry.isFolder && !isTrashed(id, entry) {
            if let digest = entry.digest {
                byDigest[digest, default: []].append(id)
            }
        }
        let candidates = unmatched
        unmatched = []
        for item in candidates {
            if !item.isFolder, let digest = item.digest, var ids = byDigest[digest], let id = ids.popLast() {
                byDigest[digest] = ids
                take(id, item)
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func take(_ id: SyncRecordID, _ item: ScannedItem) {
        matched[id] = item
        vanished[id] = nil
    }
}

/// Finds the file that is an entry's own, wherever it is now.
private struct OwnItems {
    struct Owner {
        let id: SyncRecordID
        let path: String
        let created: Date?
    }

    private var byFileID: [UInt64: ScannedItem] = [:]
    /// Those no entry holds, by when they were created.
    private var byCreated: [Date: [ScannedItem]] = [:]
    private var owners: [UInt64: Owner] = [:]
    /// `nil` for more than one, as of copies, or files out of one archive.
    private var ownersByCreated: [Date: Owner?] = [:]
    /// Entries whose own file left the folder, with nothing of its date at its place.
    private var lost: [Date: [(owner: Owner, fileID: UInt64?)]] = [:]
    private let kept: (UInt64) -> String?
    /// Entries by what they held that isn't at their places now.
    private var gone: [String: [Owner]] = [:]

    init(
        _ items: [ScannedItem], listing: [ScannedItem], entries: [SyncRecordID: SyncBaseStore.Entry], kept: @escaping (UInt64) -> String?
    ) {
        self.kept = kept
        var createdAt: [String: Date] = [:]
        for (id, entry) in entries where !entry.isFolder {
            let owner = Owner(id: id, path: entry.path, created: entry.created)
            if let fileID = entry.fileID {
                owners[fileID] = owner
            }
            if let created = entry.created {
                ownersByCreated[created] = ownersByCreated[created] == nil ? .some(owner) : .some(nil)
                createdAt[entry.path.lowercased()] = created
            }
        }
        for item in items where !item.isFolder {
            if let fileID = item.fileID {
                byFileID[fileID] = item
            }
        }
        // Another sync's too, which may be an entry's own that took its name.
        for item in listing where !item.isFolder {
            // One still at an entry's place is that entry's, saved since.
            if let created = item.created, item.fileID.flatMap({ owners[$0] }) == nil, createdAt[item.path.lowercased()] != created {
                byCreated[created, default: []].append(item)
            }
        }
        let createdAtNow = Dictionary(listing.map { ($0.path.lowercased(), $0.created) }) { first, _ in first }
        let digestNow = Dictionary(listing.map { ($0.path.lowercased(), $0.digest) }) { first, _ in first }
        let createdNow = Dictionary(listing.compactMap { item in item.fileID.map { ($0, item.created) } }) { first, _ in first }
        for (id, entry) in entries where !entry.isFolder {
            if let digest = entry.digest, digestNow[entry.path.lowercased()] != digest {
                gone[digest, default: []].append(Owner(id: id, path: entry.path, created: entry.created))
            }
            if let created = entry.created, entry.fileID.flatMap({ createdNow[$0] }) != created,
               createdAtNow[entry.path.lowercased()] != created {
                lost[created, default: []].append((Owner(id: id, path: entry.path, created: created), entry.fileID))
            }
        }
    }

    /// Whether `place`, at the place of `entry`, is another's file that a tool wrote anew there, as `git` renames one: it holds
    /// just what that did, now gone from its own place. A save of `entry`'s own keeps when it was created.
    func isAnothersWrittenAnew(_ place: ScannedItem?, for entry: SyncBaseStore.Entry, isOther: (Owner) -> Bool) -> Bool {
        guard let place, let digest = place.digest, digest != entry.digest, place.created != entry.created else {
            return false
        }
        return gone[digest]?.contains(where: isOther) == true
    }

    /// `entry`'s item, by its file identifier, which means another file on another volume, as after a restore.
    func item(of entry: SyncBaseStore.Entry) -> ScannedItem? {
        guard let item = entry.fileID.flatMap({ byFileID[$0] }), entry.created == nil || item.created == entry.created else {
            return nil
        }
        return item
    }

    /// Whether `entry`'s own file may be either the one at its place, `place`, or one elsewhere: that was created when it was,
    /// as is `entry`'s saved since and moved, but also a copy the person made and edited, while another app saves the note
    /// itself as a new file. An untouched copy keeps when it was modified as well.
    func isUncertain(_ entry: SyncBaseStore.Entry, at place: ScannedItem?, isBackup: (String) -> Bool) -> Bool {
        guard let created = entry.created, let place, place.created != created else {
            return false
        }
        return byCreated[created]?.contains { $0.modified != entry.modified && !isBackup($0.path) } == true
    }

    /// Whether `entry`'s own file is out of the folder, as in the Trash, with `place` made at its place since. An editor that
    /// writes its saves to a new file removes the old one, or keeps it as a backup.
    func isKept(_ entry: SyncBaseStore.Entry, awayFrom place: ScannedItem?, isBackup: (String) -> Bool) -> Bool {
        guard let place, let fileID = entry.fileID, place.fileID != fileID, place.created != entry.created else {
            return false
        }
        return kept(fileID).map { !isBackup($0) } == true
    }

    /// Whether `place`, at the place of `id` and created when it was, may be a copy of it saved since and given its name: one
    /// that isn't `isPassing`, as an app makes while it saves, is gone from where it was. One in the Trash wasn't saved.
    func mayBeAnothers(_ place: ScannedItem?, than id: SyncRecordID, isPassing: (Owner) -> Bool) -> Bool {
        place?.created.flatMap { lost[$0] }?.contains { lost in
            lost.owner.id != id && !isPassing(lost.owner) && lost.fileID.flatMap(kept) == nil
        } == true
    }

    /// The entry whose own file `item` is, by its file identifier, or, saved since, by when it was created: with the
    /// entry's file still where it was, `item` is a copy, which keeps that date.
    func owner(of item: ScannedItem) -> Owner? {
        if let owner = item.fileID.flatMap({ owners[$0] }), owner.created == nil || owner.created == item.created {
            return owner
        }
        guard let created = item.created, let owner = ownersByCreated[created] ?? nil else {
            return nil
        }
        return lost[created]?.contains { $0.owner.id == owner.id } == true ? owner : nil
    }
}
