import Foundation

extension SyncBaseStore {
    func base(_ id: SyncRecordID) -> Base? {
        zones[id.zone]?.bases[id.name]
    }

    func entry(_ id: SyncRecordID) -> Entry? {
        zones[id.zone]?.entries[id.name]
    }

    func pending(_ id: SyncRecordID) -> Pending? {
        zones[id.zone]?.pending[id.name]
    }

    /// The digest iCloud refused `id` as too large with, so the same content isn't sent again.
    func tooLarge(_ id: SyncRecordID) -> String? {
        zones[id.zone]?.tooLarge[id.name]
    }

    /// The names of the records that a record agreed in `zone` names as its `parent`.
    func parentNames(in zone: SyncZone) -> Set<String> {
        guard let records = zones[zone] else {
            return []
        }
        return Set(records.bases.filter { records.newer[$0.key] == nil }.values.compactMap(\.parent) + records.newer.values.compactMap(\.parent))
    }

    /// The IDs of `zone`'s records with a base.
    func baseIDs(in zone: SyncZone) -> [SyncRecordID] {
        zones[zone]?.bases.keys.map { SyncRecordID(zone: zone, name: $0) } ?? []
    }

    /// `zone`'s folders and files as this Mac last held them.
    func entries(in zone: SyncZone) -> [SyncRecordID: Entry] {
        Dictionary(uniqueKeysWithValues: (zones[zone]?.entries ?? [:]).map { (SyncRecordID(zone: zone, name: $0.key), $0.value) })
    }

    /// The shares of `zone`'s notes as last fetched, by their record's name.
    func shares(in zone: SyncZone) -> [String: Share] {
        zones[zone]?.shares ?? [:]
    }

    /// The names accounts' versions in `zone` last gave them, by user record name (`Records.names`).
    func names(in zone: SyncZone) -> [String: String] {
        zones[zone]?.names ?? [:]
    }

    /// The shared note `id`'s latest edits, oldest first.
    func edits(of id: SyncRecordID) -> [Edit] {
        zones[id.zone]?.edits[id.name] ?? []
    }

    func pendingIDs(in zone: SyncZone) -> [SyncRecordID] {
        zones[zone]?.pending.keys.map { SyncRecordID(zone: zone, name: $0) } ?? []
    }

    /// Whether a deletion waits to be sent, in any zone.
    var hasPendingDeletion: Bool {
        zones.values.contains { $0.pending.values.contains(where: \.isDeletion) }
    }

    /// Every zone with a record synced here.
    var syncedZones: Set<SyncZone> {
        Set(zones.filter { !$0.value.bases.isEmpty }.keys)
    }

    func hasBases(in zone: SyncZone) -> Bool {
        zones[zone]?.bases.isEmpty == false
    }
}

extension SyncBaseStore.Entry {
    /// `item`, as found at `path`, holding `digest`; all but those are unknown of one that's `nil`.
    init(_ item: ScannedItem?, at path: String, isFolder: Bool = false, digest: String? = nil) {
        self.init(
            path: path, isFolder: isFolder, digest: digest, size: item?.size, modified: item?.modified, fileID: item?.fileID, created: item?.created
        )
    }
}
