import Foundation

/// Another device's changes to files open with edits not yet saved. Each holds its downloaded copy, which nothing else
/// removes, so every way one leaves removes it.
struct HeldRecords {
    private(set) var records: [SyncRecordID: SyncRecord] = [:]
    /// How many wait in each zone, counted as they change: a full disk can hold thousands, and each asks (`noteHeld`).
    private(set) var zones: [SyncZone: Int] = [:]

    var isEmpty: Bool {
        records.isEmpty
    }

    subscript(id: SyncRecordID) -> SyncRecord? {
        records[id]
    }

    /// Keeps `record` to apply later, dropping the downloaded copy of any version it replaces.
    mutating func hold(_ record: SyncRecord) {
        if case .file(let previous)? = records[record.id]?.content, record.content != .file(previous) {
            try? FileManager.default.removeItem(at: previous)
        }
        if records.updateValue(record, forKey: record.id) == nil {
            zones[record.id.zone, default: 0] += 1
        }
    }

    /// Forgets what waited for `id`, and its downloaded copy unless that's `keeping`.
    mutating func drop(_ id: SyncRecordID, keeping: SyncContent? = nil) {
        if case .file(let staged)? = records[id]?.content, keeping != .file(staged) {
            try? FileManager.default.removeItem(at: staged)
        }
        if records.removeValue(forKey: id) != nil, let count = zones[id.zone] {
            zones[id.zone] = count > 1 ? count - 1 : nil
        }
    }

    mutating func drop(in zone: SyncZone) {
        for id in records.keys where id.zone == zone {
            drop(id)
        }
    }

    /// Removes the downloaded copies of `fetched` that wait here for nothing: one applied is in place already, and one
    /// skipped, as for a workspace that takes no changes now, would otherwise stay until the next connection.
    func discardStaged(_ fetched: [SyncRecord]) {
        for record in fetched {
            if case .file(let staged) = record.content, records[record.id]?.content != .file(staged) {
                try? FileManager.default.removeItem(at: staged)
            }
        }
    }

    /// Whether a file waiting here in `zone` is to be at `path` (lowercased).
    func claims(_ path: String, in zone: SyncZone) -> Bool {
        records.values.contains { record in
            record.id.zone == zone && SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path.lowercased() == path
        }
    }
}

extension SyncBaseStore {
    func noteHeld(_ held: HeldRecords) {
        let zones = Set(held.zones.keys.map(\.storageKey))
        if zones != state.holding {
            update { $0.holding = zones }
        }
    }

    /// Asks for everything again where a change was held as Markneat last ended. Their workspaces send nothing that never
    /// synced until it's applied, which may be the same items (`WorkspaceSync.isClaimedByHeld`).
    func refetchHeld() {
        guard !state.holding.isEmpty else {
            return
        }
        update { state in
            state.needsRefetch = true
            state.rejoining.formUnion(state.holding.compactMap { SyncZone(storageKey: $0)?.workspace })
            state.holding = []
        }
    }
}
