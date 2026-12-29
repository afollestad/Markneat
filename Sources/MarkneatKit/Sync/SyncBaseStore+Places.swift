import Foundation

extension SyncBaseStore {
    /// When the files of the fetch being applied took their paths.
    struct FetchedPlaces {
        /// Of those that others' versions put at new paths, as they say.
        fileprivate(set) var claims: [SyncRecordID: Date] = [:]
        /// Of each, applied yet or not, as it says.
        fileprivate var arriving: [SyncRecordID: Date] = [:]
    }

    var claims: [SyncRecordID: Date] {
        fetched.claims
    }

    func startsApplying(_ records: [SyncRecord]) {
        fetched = FetchedPlaces()
        fetched.arriving = records.reduce(into: [:]) { $0[$1.id] = $1.type == .file ? Base().agreeing(with: $1).placedAt : nil }
    }

    /// What's agreed of `id`, dated as its version in the fetch says where that's later: it may have left its path and come
    /// back, and records come in any order.
    func occupying(_ id: SyncRecordID) -> Base? {
        guard var base = base(id), let arriving = fetched.arriving[id] else {
            return base(id)
        }
        base.placedAt = max(base.placedAt ?? .distantPast, arriving)
        return base
    }

    /// `base`, about to be agreed of `record`, with `carriedTo` as it still holds, and `placedAt` as the server saw it where
    /// another account's version took the path: what that says of itself (`claims`) could give a file in one share a name
    /// another has (`WorkspaceSync.yields`).
    func placed(_ base: Base, by record: SyncRecord) -> Base {
        var base = base
        base.broughtTo = carriedTo(record.id, from: base.path)
        guard !record.isOwn else {
            return base
        }
        if let before = self.base(record.id), before.path?.lowercased() == base.path?.lowercased() {
            // A later time is one that left the path and came back, unheard here. One that claims its old time anyway isn't told
            // apart: the server keeps no earlier versions.
            base.placedAt = [before.placedAt, base.placedAt].compactMap(\.self).max()
            return base
        }
        fetched.claims[record.id] = base.placedAt ?? record.trustedEditedAt
        base.placedAt = record.serverModifiedAt
        return base
    }

    /// `Base.carriedTo` for a version arriving that places `id` at `path`: the Mac that sent it may still have to hear of
    /// the folder's move.
    func carriedTo(_ id: SyncRecordID, from path: String?) -> String? {
        base(id).flatMap { $0.path == path ? $0.carriedTo : nil }
    }

    /// Notes where other Macs took the item `id`, keeping what `setBase` forgets, as that iCloud refused its content.
    func setBroughtTo(_ path: String, of id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.bases[id.name]?.broughtTo = path }
    }

    /// Whether `id`, back at its agreed path here, has to go out for other Macs to put it there (`Base.carriedTo`): not in a
    /// folder that is to go back itself, which they move with what it holds.
    func isOwedBack(_ id: SyncRecordID) -> Bool {
        guard let base = base(id), let carried = base.carriedTo, let path = base.path, entry(id)?.path == path else {
            return false
        }
        let holding = folder(holding: path, in: id.zone).flatMap { self.base($0) }
        return holding.flatMap { $0.carriedTo ?? $0.path } != (carried as NSString).deletingLastPathComponent
    }

    /// Whether `id` was moved back to its agreed path here, by itself or with a folder that was, rather than carried there by
    /// undoing the move that took it away.
    func wasMovedBack(_ id: SyncRecordID) -> Bool {
        guard base(id)?.carriedTo != nil, let path = entry(id)?.path else {
            return false
        }
        return isOwedBack(id) || folder(holding: path, in: id.zone).map(wasMovedBack) ?? false
    }

    private func folder(holding path: String, in zone: SyncZone) -> SyncRecordID? {
        let folder = (path as NSString).deletingLastPathComponent
        let holds = { (entry: Entry?) in entry?.isFolder == true && entry?.path == folder }
        if lastHolding?.zone != zone || !holds(lastHolding.flatMap(entry)) {
            lastHolding = zones[zone]?.entries.first { holds($0.value) }.map { SyncRecordID(zone: zone, name: $0.key) }
        }
        return lastHolding
    }

    /// The folders by where they were before a move of them agreed here (`Records.earlierFolders`).
    func earlierFolders(in zone: SyncZone) -> [String: SyncRecordID] {
        (zones[zone]?.earlierFolders ?? [:]).mapValues { SyncRecordID(zone: zone, name: $0) }
    }

    /// The folders whose place before an agreed move held `path`.
    func earlierFolders(holding path: String, in zone: SyncZone) -> [SyncRecordID] {
        guard let earlier = zones[zone]?.earlierFolders, !earlier.isEmpty else {
            return []
        }
        let components = path.lowercased().split(separator: "/")
        return components.indices.dropFirst().compactMap { count in
            earlier[components[..<count].joined(separator: "/")].map { SyncRecordID(zone: zone, name: $0) }
        }
    }
}
