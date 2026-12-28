import Foundation

/// What outlives this Mac forgetting a zone (`forget`).
extension SyncBaseStore {
    /// What the file at `path` in `zone` held when last agreed before this Mac forgot the zone, if it kept that.
    func priorDigest(of path: String, in zone: SyncZone) -> String? {
        zones[zone]?.priorDigests[path.lowercased()]
    }

    /// Whether the file at `path`, whose `priorDigest` is kept, was last agreed as `id`.
    func wasAgreed(_ id: SyncRecordID, at path: String) -> Bool {
        zones[id.zone]?.priorNames[path.lowercased()] == id.name
    }

    /// Every digest `zone` keeps of what its files held before this Mac forgot it, by lowercased path.
    func priorDigests(in zone: SyncZone) -> [String: String] {
        zones[zone]?.priorDigests ?? [:]
    }

    /// The zones keeping what outlives this Mac forgetting them (`forget`).
    var zonesWithHistory: Set<SyncZone> {
        Set(zones.filter { _, records in
            !records.priorDigests.isEmpty || !records.keptOut.isEmpty || !records.unreadNotes.isEmpty
        }.keys)
    }

    /// Keeps only `kept` of the digests `zone` keeps of what its files held before this Mac forgot it.
    func setPriorDigests(_ kept: [String: String], in zone: SyncZone) {
        guard kept != priorDigests(in: zone) else {
            return
        }
        changeRecords(in: zone) { records in
            records.priorDigests = kept
            records.priorNames = records.priorNames.filter { kept[$0.key] != nil }
        }
    }

    func dropHistory(in zone: SyncZone) {
        guard zonesWithHistory.contains(zone) else {
            return
        }
        changeRecords(in: zone) { records in
            (records.priorDigests, records.priorNames) = ([:], [:])
            records.keptOut = [:]
            (records.unreadNotes, records.copies) = ([], [:])
        }
    }

    /// Drops what `zone` keeps of what the file at `path` held before this Mac forgot the zone.
    func dropPriorDigest(of path: String, in zone: SyncZone) {
        guard priorDigest(of: path, in: zone) != nil else {
            return
        }
        changeRecords(in: zone) { $0.dropPrior(at: path.lowercased()) }
    }
}

extension SyncBaseStore.Records {
    mutating func dropPrior(at path: String) {
        (priorDigests[path], priorNames[path]) = (nil, nil)
    }

    /// Drops what's kept of the file at `path` (lowercased) once `name` is agreed there, but for one that went beside it.
    mutating func dropPrior(at path: String, for name: String) {
        if (priorNames[path] ?? name) == name || entries[name]?.path.lowercased() == path {
            dropPrior(at: path)
        }
    }
}
