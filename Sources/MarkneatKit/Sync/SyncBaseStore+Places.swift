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

    /// `base`, about to be agreed of `record`, with `placedAt` as the server saw it where another account's version took the
    /// path: what that says of itself (`claims`) could give a file in one share a name another has (`WorkspaceSync.yields`).
    func placed(_ base: Base, by record: SyncRecord) -> Base {
        guard !record.isOwn else {
            return base
        }
        var base = base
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
