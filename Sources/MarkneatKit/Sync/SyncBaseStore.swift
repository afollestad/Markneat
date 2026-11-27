import CryptoKit
import Foundation

/// What sync remembers on this Mac, per iCloud account: for each record, what it last agreed with the server on and the
/// server's opaque version; each folder and file as this Mac's folder last held it, under the record that syncs it;
/// which local edits still wait to be sent; and the workspaces it holds back.
///
/// Kept in `<directory>/<account>/state.json`, whose folder is a digest of the account, so one account's bases never
/// meet another's records. The person's choices are also kept apart in `choices.json`, written only when they change,
/// so a damaged `state.json` can't bring back a workspace kept out. A text file's agreed content is kept under `Bases/`
/// for merging (`LineMerge`): the workspaces' own files are in Application Support beside it, so this adds no exposure.
@MainActor
final class SyncBaseStore {
    /// What this Mac and the server last agreed a record held.
    struct Base: Codable, Equatable {
        /// A folder's or file's path in its workspace.
        var path: String?
        /// A file's content digest, or the digest of the settings payload.
        var digest: String?
        /// A workspace's name.
        var name: String?
        /// The server's version, opaque.
        var systemFields: Data?
        /// The server's tag for that version (`SyncRecord.changeTag`).
        var changeTag: String?
        /// A file's `SyncPayloads.File.origin`, carried into each version this Mac sends.
        var origin: String?
        /// The path the server's version still names, once `path` followed the folder another Mac moved
        /// (`WorkspaceSync.moveEntries`), or a version naming it was placed by that move (`WorkspaceSync.placement`): a
        /// version placing the item in the same folder again, as it was or renamed, comes from a Mac that hadn't seen the
        /// move.
        var movedFrom: String?

        /// This base as the server's version of `record`.
        func agreeing(with record: SyncRecord) -> Base {
            var base = self
            base.systemFields = record.systemFields
            base.changeTag = record.changeTag
            return base
        }
    }

    /// A folder or file as this Mac's folder last held it. The size, modification date, and file identifier say
    /// whether it changed since (a digest is computed again only then) and follow a rename.
    struct Entry: Codable, Equatable {
        var path: String
        var isFolder: Bool
        var digest: String?
        var size: Int?
        var modified: Date?
        var fileID: UInt64?
    }

    /// An edit not yet confirmed saved: when it was made, and a fingerprint of what it holds, so reconciling an unchanged
    /// edit again keeps its time.
    struct Pending: Codable, Equatable {
        var editedAt: Date
        /// What's queued, or `nil` for a deletion.
        var fingerprint: String?

        var isDeletion: Bool {
            fingerprint == nil
        }
    }

    struct State: Codable, Equatable {
        var bases: [String: Base] = [:]
        var entries: [String: Entry] = [:]
        var pending: [String: Pending] = [:]
        /// Workspaces that stay on this Mac and no longer sync: their zone vanished without a tombstone, or their
        /// deletion on another Mac was declined.
        var detached: Set<WorkspaceID> = []
        /// Workspaces deleted on purpose, by another Mac or, once its zone is gone, this one.
        var tombstones: Set<WorkspaceID> = []
        /// Workspaces deleted here whose tombstone must be saved before their zone is deleted.
        var outgoingTombstones: Set<WorkspaceID> = []
        /// Workspaces whose tombstone is saved and whose zone still has to be deleted.
        var outgoingZoneDeletions: Set<WorkspaceID> = []
        /// Workspaces another Mac deleted that sync here again, whose tombstone this Mac still has to delete, withdrawing
        /// the deletion, once what it holds of them is up (`WorkspaceSync.isUp`).
        var outgoingWithdrawals: Set<WorkspaceID> = []
        /// Workspaces another Mac deleted, waiting for the person to confirm here.
        var awaitingConfirmation: [WorkspaceID] = []
        /// Workspaces holding records a newer Markneat wrote, held back until this one is updated.
        var deferred: Set<WorkspaceID> = []
        /// Whether the settings record was held back likewise.
        var settingsDeferred = false
        /// `SyncBaseStore.version` when something was last deferred, so only an update fetches it all again.
        var deferredAt: Int?
        /// Records iCloud refused as too large, by the digest refused, so the same content isn't sent again.
        var tooLarge: [String: String] = [:]
        /// The transport's own state (`CKSyncEngine.State.Serialization`), saved only once what it covers is applied.
        var transportState: Data?
        /// Whether some fetched change couldn't be applied, so everything must be fetched again; cleared only once a whole
        /// fetch is applied.
        var needsRefetch = false
        /// How far this Mac's clock runs ahead of the server's, as the latest save measured it.
        var clockSkew: TimeInterval = 0
        /// Whether the copy taken before syncing starts from no bases was made, so a quit midway doesn't retake it from
        /// what was half merged.
        var backedUp = false
        /// Whether a whole fetch has been applied while workspaces sync: until then an item that never synced can't tell
        /// whether the account already holds it, so it isn't sent (`WorkspaceSync.mayGoOut`).
        var wholeFetchApplied = false
        /// Workspaces synced again after being kept here (`WorkspaceSync.syncAgain`), after a deletion still asked about
        /// was withdrawn, or whose folder was made again at a launch (`InternalWorkspaceRegistry.remadeFolders`), whose
        /// zone this Mac forgot; holding another Mac's change that waited for unsaved edits as sync stopped
        /// (`WorkspaceSync.flush`); held back for a newer Markneat's records until an update; or whose changes arrived
        /// while its folder was moved outside Markneat (`WorkspaceSync.syncRoot`). Nothing of theirs that never synced
        /// goes out until a whole fetch has applied what the zone already holds.
        var rejoining: Set<WorkspaceID> = []
        /// What each file of a zone forgotten while its workspace stays here (kept apart, or merging again) held when last
        /// agreed: digests by lowercased path, under the zone's name, each kept until the file is agreed again, a conflict
        /// copy takes its path, it's gone as the workspace merges, or the workspace goes. When they merge, a file unchanged
        /// since takes the zone's version when that supersedes it (`SyncPayloads.File.basedOn`, `origin`), and otherwise
        /// is kept beside it, unless a Welcome note merges over its templates.
        var priorDigests: [String: [String: String]] = [:]
        /// Workspaces whose zone's records a fetch skipped while they were deleted or asked about here, so withdrawing that
        /// deletion fetches everything again.
        var skipped: Set<WorkspaceID> = []

        init() {}

        /// Each field on its own, so damage to one, such as the bases, doesn't lose which workspaces are held back.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func field<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
                (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
            }
            bases = field(.bases, [:])
            entries = field(.entries, [:])
            pending = field(.pending, [:])
            detached = field(.detached, [])
            tombstones = field(.tombstones, [])
            outgoingTombstones = field(.outgoingTombstones, [])
            outgoingZoneDeletions = field(.outgoingZoneDeletions, [])
            outgoingWithdrawals = field(.outgoingWithdrawals, [])
            awaitingConfirmation = field(.awaitingConfirmation, [])
            deferred = field(.deferred, [])
            settingsDeferred = field(.settingsDeferred, false)
            deferredAt = field(.deferredAt, nil)
            tooLarge = field(.tooLarge, [:])
            transportState = field(.transportState, nil)
            needsRefetch = field(.needsRefetch, false)
            clockSkew = field(.clockSkew, 0)
            backedUp = field(.backedUp, false)
            wholeFetchApplied = field(.wholeFetchApplied, false)
            rejoining = field(.rejoining, [])
            priorDigests = field(.priorDigests, [:])
            skipped = field(.skipped, [])
        }

        /// The person's choices and promises still to keep, without anything a damaged file invalidates.
        var choices: State {
            var kept = State()
            kept.detached = detached
            kept.tombstones = tombstones
            kept.outgoingTombstones = outgoingTombstones
            kept.outgoingZoneDeletions = outgoingZoneDeletions
            kept.outgoingWithdrawals = outgoingWithdrawals
            kept.awaitingConfirmation = awaitingConfirmation
            return kept
        }

        mutating func adopt(_ choices: State) {
            detached = choices.detached
            tombstones = choices.tombstones
            outgoingTombstones = choices.outgoingTombstones
            outgoingZoneDeletions = choices.outgoingZoneDeletions
            outgoingWithdrawals = choices.outgoingWithdrawals
            awaitingConfirmation = choices.awaitingConfirmation
        }
    }

    /// This version's sync schema, which a record must not exceed to be applied.
    static let version = SyncPayloads.schemaVersion
    /// The folder in an account's that holds the copy made before its first sync (`WorkspaceSync.backUp`).
    static let backupFolderName = "Backup"

    let directory: URL
    private(set) var state: State
    private var isDirty = false
    /// The choices `choices.json` holds.
    private var savedChoices: State?

    /// Opens `account`'s state under `directory`: empty when there's none, and only the person's choices when it can't be
    /// read, after setting the damaged file aside.
    init(directory: URL, account: String) {
        self.directory = directory.appendingPathComponent(Self.folderName(for: account), isDirectory: true)
        let url = self.directory.appendingPathComponent("state.json")
        let choices = (try? Data(contentsOf: self.directory.appendingPathComponent("choices.json")))
            .flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        savedChoices = choices?.choices
        if let data = try? Data(contentsOf: url) {
            if var decoded = try? JSONDecoder().decode(State.self, from: data) {
                // The choices file is written first and decoded on its own, so it holds the choices last made.
                if let choices {
                    decoded.adopt(choices.choices)
                }
                state = decoded
            } else {
                UndecodableFileBackup.preserve(url)
                state = choices?.choices ?? State()
                isDirty = true
            }
        } else {
            state = choices?.choices ?? State()
        }
    }

    /// The account's folder name: a hash of its identifier, so the folder doesn't name it.
    static func folderName(for account: String) -> String {
        SHA256.hash(data: Data(("markneat-account:" + account).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Reading

    func base(_ id: SyncRecordID) -> Base? {
        state.bases[id.description]
    }

    func entry(_ id: SyncRecordID) -> Entry? {
        state.entries[id.description]
    }

    func pending(_ id: SyncRecordID) -> Pending? {
        state.pending[id.description]
    }

    /// The IDs of `zone`'s records with a base.
    func baseIDs(in zone: SyncZone) -> [SyncRecordID] {
        ids(in: state.bases.keys, zone: zone)
    }

    /// `zone`'s folders and files as this Mac last held them.
    func entries(in zone: SyncZone) -> [SyncRecordID: Entry] {
        let prefix = zone.name + "/"
        var found: [SyncRecordID: Entry] = [:]
        for (key, entry) in state.entries where key.hasPrefix(prefix) {
            found[SyncRecordID(zone: zone, name: String(key.dropFirst(prefix.count)))] = entry
        }
        return found
    }

    func pendingIDs(in zone: SyncZone) -> [SyncRecordID] {
        ids(in: state.pending.keys, zone: zone)
    }

    /// Every zone with a record synced here.
    var syncedZones: Set<SyncZone> {
        Set(state.bases.keys.compactMap { $0.split(separator: "/").first.flatMap { SyncZone(name: String($0)) } })
    }

    func hasBases(in zone: SyncZone) -> Bool {
        let prefix = zone.name + "/"
        return state.bases.keys.contains { $0.hasPrefix(prefix) }
    }

    private func ids(in keys: some Sequence<String>, zone: SyncZone) -> [SyncRecordID] {
        let prefix = zone.name + "/"
        return keys.filter { $0.hasPrefix(prefix) }.map { SyncRecordID(zone: zone, name: String($0.dropFirst(prefix.count))) }
    }

    // MARK: - Writing

    /// Changes the state. Marked changed without comparing, since comparing the whole state on every record would make
    /// applying a large workspace quadratic.
    func update(_ body: (inout State) -> Void) {
        body(&state)
        isDirty = true
    }

    /// Records `base` as what this Mac and the server now agree `id` holds, keeping the server's version when `base`
    /// carries none.
    func setBase(_ id: SyncRecordID, _ base: Base) {
        let key = id.description
        var base = base
        if base.systemFields == nil {
            base.systemFields = state.bases[key]?.systemFields
            base.changeTag = state.bases[key]?.changeTag
        }
        state.bases[key] = base
        state.tooLarge[key] = nil
        // Agreed again: what the file held before this Mac forgot its zone no longer serves.
        if let path = base.path?.lowercased(), state.priorDigests[id.zone.name]?.removeValue(forKey: path) != nil,
           state.priorDigests[id.zone.name]?.isEmpty == true {
            state.priorDigests[id.zone.name] = nil
        }
        isDirty = true
    }

    func removeBase(_ id: SyncRecordID) {
        state.bases[id.description] = nil
        setBaseContent(nil, for: id)
        isDirty = true
    }

    func setEntry(_ id: SyncRecordID, _ entry: Entry?) {
        state.entries[id.description] = entry
        isDirty = true
    }

    /// Notes an edit to send: a new time only when what it holds changed since it was queued.
    func notePending(_ id: SyncRecordID, fingerprint: String?, at date: Date) {
        let key = id.description
        if let existing = state.pending[key], existing.fingerprint == fingerprint {
            return
        }
        state.pending[key] = Pending(editedAt: date, fingerprint: fingerprint)
        isDirty = true
    }

    func clearPending(_ id: SyncRecordID) {
        guard state.pending[id.description] != nil else {
            return
        }
        state.pending[id.description] = nil
        isDirty = true
    }

    /// Drops everything kept for `zone`'s records. `keepingPriorDigests`, as when its workspace stays here, keeps each
    /// file's agreed digest (`State.priorDigests`), beside those kept before for files not agreed since.
    func forget(_ zone: SyncZone, keepingPriorDigests: Bool = false) {
        let prefix = zone.name + "/"
        var prior: [String: String] = [:]
        for (key, base) in state.bases where key.hasPrefix(prefix) {
            if let path = base.path, let digest = base.digest {
                prior[path.lowercased()] = digest
            }
        }
        if !keepingPriorDigests {
            state.priorDigests[zone.name] = nil
        } else if !prior.isEmpty {
            state.priorDigests[zone.name, default: [:]].merge(prior) { _, agreed in agreed }
        }
        state.bases = state.bases.filter { !$0.key.hasPrefix(prefix) }
        state.entries = state.entries.filter { !$0.key.hasPrefix(prefix) }
        state.pending = state.pending.filter { !$0.key.hasPrefix(prefix) }
        state.tooLarge = state.tooLarge.filter { !$0.key.hasPrefix(prefix) }
        try? FileManager.default.removeItem(at: basesDirectory.appendingPathComponent(zone.name, isDirectory: true))
        isDirty = true
    }

    /// What the file at `path` in `zone` held when last agreed before this Mac forgot the zone, if it kept that.
    func priorDigest(of path: String, in zone: SyncZone) -> String? {
        state.priorDigests[zone.name]?[path.lowercased()]
    }

    // MARK: - Base contents

    private var basesDirectory: URL {
        directory.appendingPathComponent("Bases", isDirectory: true)
    }

    private func baseContentURL(_ id: SyncRecordID) -> URL {
        basesDirectory.appendingPathComponent(id.zone.name, isDirectory: true).appendingPathComponent(id.name)
    }

    /// The agreed content of a text file, for merging; `nil` when none was kept.
    func baseContent(_ id: SyncRecordID) -> Data? {
        try? Data(contentsOf: baseContentURL(id))
    }

    /// Keeps `data` as `id`'s agreed content, or drops it. Best effort: a merge without it saves a conflict copy instead.
    func setBaseContent(_ data: Data?, for id: SyncRecordID) {
        let url = baseContentURL(id)
        guard let data else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Saving

    /// Writes the state if it changed, readable by this user only. A write that fails is retried with the next one;
    /// what's lost meanwhile is redone by the next reconcile against the bases still on disk.
    func save() {
        guard isDirty else {
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let choices = state.choices
            if choices != savedChoices {
                try write(choices, to: "choices.json")
                savedChoices = choices
            }
            try write(state, to: "state.json")
            isDirty = false
        } catch {
            // Kept dirty, so the next save tries again.
        }
    }

    private func write(_ state: State, to name: String) throws {
        let url = directory.appendingPathComponent(name)
        try JSONEncoder().encode(state).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Drops what this Mac knew of the account's server: a cache, so it goes for good rather than to the Trash. Which
    /// workspaces stay out of the account is the person's choice, so it stays, and so does the backup. After its data was
    /// deleted from iCloud that's all; coming back to the account (`keepingChoices`), the deletions still owed to it and
    /// the ones still to confirm stay too.
    func reset(keepingChoices: Bool = false) {
        var kept = keepingChoices ? state.choices : State()
        kept.detached = state.detached
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name != Self.backupFolderName {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        state = kept
        savedChoices = nil
        isDirty = true
        save()
    }

    /// Whether syncing starts from no bases, unbacked: an account's first sync on this Mac, before which
    /// `WorkspaceSync` backs up, since a merge without bases can't tell which side changed.
    var isFirstSync: Bool {
        !state.backedUp
    }
}
