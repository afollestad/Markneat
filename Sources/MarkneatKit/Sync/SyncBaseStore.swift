import CryptoKit
import Foundation

/// What sync remembers on this Mac, per iCloud account: for each record, what it last agreed with the server on and the
/// server's opaque version; each folder and file as this Mac's folder last held it, under the record that syncs it;
/// which local edits still wait to be sent; and the workspaces it holds back.
///
/// Kept under `<directory>/<account>/`, whose folder is a digest of the account, so one account's bases never meet
/// another's records. Each zone's records are a file of their own under `Zones/`, so a save rewrites only the zones that
/// changed, and `state.json` holds the rest (`State`), naming each zone's file: written last, it's what makes a save take
/// effect, and a quit before it leaves the save before whole. The person's choices are also kept apart in
/// `choices.json`, written only when they change, so a damaged `state.json` can't bring back a workspace kept out. A text
/// file's agreed content is kept under `Bases/` for merging (`LineMerge`): the workspaces' own files are in Application
/// Support beside it, so this adds no exposure.
@MainActor
final class SyncBaseStore {
    /// This version's sync schema, which a record must not exceed to be applied.
    nonisolated static let version = SyncPayloads.sharedSchemaVersion
    /// The folder in an account's that holds the copy made before its first sync (`WorkspaceSync.backUp`).
    static let backupFolderName = "Backup"

    let directory: URL
    private(set) var state: State
    /// Written only here, through `changeRecords`, which marks what to save.
    private(set) var zones: [SyncZone: Records] = [:]
    /// Whether `state` changed since it was saved.
    private var isDirty = false
    /// The zones whose records changed since they were saved.
    private var dirtyZones: Set<SyncZone> = []
    /// Each zone's folders by where they're agreed to be, lowercased: worked out when first asked for and kept up to date,
    /// so noting a folder's earlier place (`setEarlierPath`) needn't visit every base.
    private var agreedFolders: [SyncZone: [String: Set<String>]] = [:]
    /// The choices `choices.json` holds.
    private var savedChoices: State?

    /// Opens `account`'s state under `directory`.
    convenience init(directory: URL, account: String) {
        self.init(directory: directory, folder: Self.folderName(for: account))
    }

    /// Opens the state in `directory`'s `folder`, an account's (`folderName(for:)`): empty when there's none, and only the
    /// person's choices when it can't be read, after setting the damaged file aside.
    init(directory: URL, folder: String) {
        self.directory = directory.appendingPathComponent(folder, isDirectory: true)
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
                loadZones()
                adoptEarlierRecords(from: data)
            } else {
                UndecodableFileBackup.preserve(url)
                state = choices?.choices ?? State()
                state.recordsLost = true
                isDirty = true
            }
        } else {
            state = choices?.choices ?? State()
        }
        // What a quit left between writing a zone's file and naming it.
        removeZoneFiles(except: state.zoneFiles)
    }

    /// The account's folder name: a hash of its identifier, so the folder doesn't name it.
    static func folderName(for account: String) -> String {
        SHA256.hash(data: Data(("markneat-account:" + account).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Writing

    /// Changes what's kept beside the records. Marked changed without comparing, since comparing on every record would
    /// make applying a large workspace quadratic.
    func update(_ body: (inout State) -> Void) {
        body(&state)
        isDirty = true
    }

    /// Records `base` as what this Mac and the server now agree `id` holds, keeping the server's version when `base`
    /// carries none; one with neither is a record made here, never saved.
    func setBase(_ id: SyncRecordID, _ base: Base) {
        var base = base
        let earlier = self.base(id)
        noteAgreedFolder(id, at: base.path, from: earlier?.path)
        if base.systemFields == nil, let earlier {
            base.systemFields = earlier.systemFields
            base.changeTag = earlier.changeTag
            base.parent = earlier.parent
            base.shareName = earlier.shareName
        }
        changeRecords(in: id.zone) { records in
            records.bases[id.name] = base
            records.tooLarge[id.name] = nil
            // Agreed again: what the file held before this Mac forgot its zone no longer serves.
            if let path = base.path?.lowercased() {
                records.priorDigests[path] = nil
                // A folder agreed where another was: the place is its own now.
                if id.name.hasPrefix(SyncRecordID.folderPrefix) {
                    records.earlierFolders[path] = nil
                }
            }
        }
    }

    func removeBase(_ id: SyncRecordID) {
        noteAgreedFolder(id, at: nil, from: base(id)?.path)
        changeRecords(in: id.zone) { records in
            records.bases[id.name] = nil
            records.edits[id.name] = nil
            if id.name.hasPrefix(SyncRecordID.folderPrefix), let earlier = records.earlierFolders.first(where: { $0.value == id.name })?.key {
                records.earlierFolders[earlier] = nil
            }
        }
        setBaseContent(nil, for: id)
    }

    /// Whether `zone`'s entries followed a move made here since it was last compared (`Records.followedMoves`).
    func hasFollowedMoves(in zone: SyncZone) -> Bool {
        zones[zone]?.followedMoves == true
    }

    func setFollowedMoves(_ followed: Bool, in zone: SyncZone) {
        guard hasFollowedMoves(in: zone) != followed else {
            return
        }
        changeRecords(in: zone) { $0.followedMoves = followed }
    }

    /// The folders by where they were before a move of them agreed here (`Records.earlierFolders`).
    func earlierFolders(in zone: SyncZone) -> [String: SyncRecordID] {
        (zones[zone]?.earlierFolders ?? [:]).mapValues { SyncRecordID(zone: zone, name: $0) }
    }

    /// Notes that the folder `id` moved from `path`, a move now agreed, and from wherever it was before no longer; unless
    /// another folder is agreed at `path`, whose it is, as it would be had that one been agreed after (`setBase`).
    func setEarlierPath(_ path: String, of id: SyncRecordID) {
        let taken = !folders(agreedAt: path, in: id.zone).subtracting([id.name]).isEmpty
        changeRecords(in: id.zone) { records in
            if let earlier = records.earlierFolders.first(where: { $0.value == id.name })?.key {
                records.earlierFolders[earlier] = nil
            }
            if !taken {
                records.earlierFolders[path.lowercased()] = id.name
            }
        }
    }

    /// The folders agreed at `path` in `zone` (`agreedFolders`).
    private func folders(agreedAt path: String, in zone: SyncZone) -> Set<String> {
        if agreedFolders[zone] == nil {
            var folders: [String: Set<String>] = [:]
            for (name, base) in zones[zone]?.bases ?? [:] where name.hasPrefix(SyncRecordID.folderPrefix) {
                if let path = base.path?.lowercased() {
                    folders[path, default: []].insert(name)
                }
            }
            agreedFolders[zone] = folders
        }
        return agreedFolders[zone]?[path.lowercased()] ?? []
    }

    /// Keeps `agreedFolders`, once worked out, up to date as the folder `id` is agreed at `path` rather than `old`.
    private func noteAgreedFolder(_ id: SyncRecordID, at path: String?, from old: String?) {
        guard id.name.hasPrefix(SyncRecordID.folderPrefix), agreedFolders[id.zone] != nil, path != old else {
            return
        }
        if let old = old?.lowercased() {
            agreedFolders[id.zone]?[old]?.remove(id.name)
            if agreedFolders[id.zone]?[old]?.isEmpty == true {
                agreedFolders[id.zone]?[old] = nil
            }
        }
        if let path = path?.lowercased() {
            agreedFolders[id.zone]?[path, default: []].insert(id.name)
        }
    }

    /// Drops the server's version of `id`, as for a record the server no longer has, so it's saved afresh.
    func forgetServerVersion(of id: SyncRecordID) {
        changeRecords(in: id.zone) { records in
            records.bases[id.name]?.systemFields = nil
            records.bases[id.name]?.changeTag = nil
            // A share goes with its note's record; a parent is this Mac's to send again.
            records.bases[id.name]?.shareName = nil
        }
    }

    /// Drops the tag of `id`'s agreed version, so a fetch from the start brings that version again.
    func forgetChangeTag(of id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.bases[id.name]?.changeTag = nil }
    }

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

    func setEntry(_ id: SyncRecordID, _ entry: Entry?) {
        changeRecords(in: id.zone) { $0.entries[id.name] = entry }
    }

    /// Notes an edit to send: a new time only when what it holds changed since it was queued.
    func notePending(_ id: SyncRecordID, fingerprint: String?, at date: Date) {
        if let existing = pending(id), existing.fingerprint == fingerprint {
            return
        }
        changeRecords(in: id.zone) { $0.pending[id.name] = Pending(editedAt: date, fingerprint: fingerprint) }
    }

    /// Notes that the person let `id`'s pending deletion stop its share (`Pending.stopsSharing`).
    func letDeletionStopSharing(_ id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.pending[id.name]?.stopsSharing = true }
    }

    /// Takes back `letDeletionStopSharing`, so `id`'s deletion waits for the person again.
    func keepDeletionAsking(_ id: SyncRecordID) {
        changeRecords(in: id.zone) { $0.pending[id.name]?.stopsSharing = nil }
    }

    func clearPending(_ id: SyncRecordID) {
        guard pending(id) != nil else {
            return
        }
        changeRecords(in: id.zone) { $0.pending[id.name] = nil }
    }

    /// Notes that iCloud refused `id` as too large holding `digest`.
    func setTooLarge(_ id: SyncRecordID, digest: String) {
        changeRecords(in: id.zone) { $0.tooLarge[id.name] = digest }
    }

    /// Drops everything kept for `zone`'s records. `keepingPriorDigests`, as when its workspace stays here, keeps each
    /// file's agreed digest (`Records.priorDigests`), beside those kept before for files not agreed since.
    func forget(_ zone: SyncZone, keepingPriorDigests: Bool = false) {
        var kept = Records()
        if keepingPriorDigests, let records = zones[zone] {
            kept.priorDigests = records.priorDigests
            for base in records.bases.values {
                if let path = base.path, let digest = base.digest {
                    kept.priorDigests[path.lowercased()] = digest
                }
            }
        }
        zones[zone] = kept.isEmpty ? nil : kept
        agreedFolders[zone] = nil
        dirtyZones.insert(zone)
        try? FileManager.default.removeItem(at: basesDirectory.appendingPathComponent(zone.storageKey, isDirectory: true))
    }

    /// What the file at `path` in `zone` held when last agreed before this Mac forgot the zone, if it kept that.
    func priorDigest(of path: String, in zone: SyncZone) -> String? {
        zones[zone]?.priorDigests[path.lowercased()]
    }

    /// Every digest `zone` keeps of what its files held before this Mac forgot it, by lowercased path.
    func priorDigests(in zone: SyncZone) -> [String: String] {
        zones[zone]?.priorDigests ?? [:]
    }

    /// The zones keeping what their files held before this Mac forgot them.
    var zonesWithPriorDigests: Set<SyncZone> {
        Set(zones.filter { !$0.value.priorDigests.isEmpty }.keys)
    }

    /// Keeps only `kept` of the digests `zone` keeps of what its files held before this Mac forgot it.
    func setPriorDigests(_ kept: [String: String], in zone: SyncZone) {
        guard kept != priorDigests(in: zone) else {
            return
        }
        changeRecords(in: zone) { $0.priorDigests = kept }
    }

    /// Drops what `zone` keeps of what the file at `path` held before this Mac forgot the zone.
    func dropPriorDigest(of path: String, in zone: SyncZone) {
        guard priorDigest(of: path, in: zone) != nil else {
            return
        }
        changeRecords(in: zone) { $0.priorDigests[path.lowercased()] = nil }
    }

    private func changeRecords(in zone: SyncZone, _ body: (inout Records) -> Void) {
        body(&zones[zone, default: Records()])
        if zones[zone]?.isEmpty == true {
            zones[zone] = nil
        }
        dirtyZones.insert(zone)
    }

    // MARK: - Base contents

    private var basesDirectory: URL {
        directory.appendingPathComponent("Bases", isDirectory: true)
    }

    /// `nil` for a name that could lead out of the folder (`SyncRecordID.isValidName`).
    private func baseContentURL(_ id: SyncRecordID) -> URL? {
        guard SyncRecordID.isValidName(id.name) else {
            return nil
        }
        return basesDirectory.appendingPathComponent(id.zone.storageKey, isDirectory: true).appendingPathComponent(id.name)
    }

    /// The agreed content of a text file, for merging; `nil` when none was kept.
    func baseContent(_ id: SyncRecordID) -> Data? {
        baseContentURL(id).flatMap { try? Data(contentsOf: $0) }
    }

    /// Keeps `data` as `id`'s agreed content, or drops it. Best effort: a merge without it saves a conflict copy instead.
    func setBaseContent(_ data: Data?, for id: SyncRecordID) {
        guard let url = baseContentURL(id) else {
            return
        }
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

    /// Writes what changed, readable by this user only: each changed zone's records to a new file, then `state.json`
    /// naming them, then the files they replace go. A write that fails is retried with the next one; what's lost meanwhile
    /// is redone by the next reconcile against the bases still on disk.
    func save() {
        guard isDirty || !dirtyZones.isEmpty else {
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let choices = state.choices
            if choices != savedChoices {
                try write(JSONEncoder().encode(choices), to: directory.appendingPathComponent("choices.json"))
                savedChoices = choices
            }
            var files = state.zoneFiles
            if !dirtyZones.isEmpty {
                try FileManager.default.createDirectory(at: zonesDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            for zone in dirtyZones {
                guard let records = zones[zone], !records.isEmpty else {
                    files[zone.storageKey] = nil
                    continue
                }
                // A file a failed save left at that number is named by nothing, so it's written over.
                let generation = (files[zone.storageKey] ?? 0) + 1
                try write(JSONEncoder().encode(records), to: zoneFileURL(zone.storageKey, generation))
                files[zone.storageKey] = generation
            }
            var saved = state
            saved.zoneFiles = files
            try write(JSONEncoder().encode(saved), to: directory.appendingPathComponent("state.json"))
            let replaced = state.zoneFiles.filter { files[$0.key] != $0.value }
            state.zoneFiles = files
            isDirty = false
            dirtyZones = []
            for (name, generation) in replaced {
                try? FileManager.default.removeItem(at: zoneFileURL(name, generation))
            }
        } catch {
            // Kept dirty, so the next save tries again.
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private var zonesDirectory: URL {
        directory.appendingPathComponent("Zones", isDirectory: true)
    }

    private func zoneFileURL(_ name: String, _ generation: Int) -> URL {
        zonesDirectory.appendingPathComponent("\(name).\(generation).json")
    }

    /// Reads each zone's records from the file `state` names. One missing or damaged is set aside, and its zone merges
    /// again as one forgotten does (`WorkspaceSync.forgetToMerge`), its text files' agreed content (`Bases/`) kept for
    /// merging: everything is fetched again, and nothing of its workspace that never synced goes out until that's applied,
    /// since without bases it can't tell what the zone already holds.
    private func loadZones() {
        for (name, generation) in state.zoneFiles {
            guard let zone = SyncZone(storageKey: name) else {
                state.zoneFiles[name] = nil
                continue
            }
            let url = zoneFileURL(name, generation)
            if let records = (try? Data(contentsOf: url)).flatMap({ try? JSONDecoder().decode(Records.self, from: $0) }) {
                zones[zone] = records
                continue
            }
            SyncLog.logger.error("A zone's sync records couldn't be read; fetching everything again")
            if FileManager.default.fileExists(atPath: url.path) {
                UndecodableFileBackup.preserve(url)
            }
            state.zoneFiles[name] = nil
            state.needsRefetch = true
            state.recordsLost = true
            if let workspace = zone.workspace {
                state.rejoining.insert(workspace)
            }
            isDirty = true
        }
    }

    /// Takes the records an earlier Markneat kept in `state.json` itself, which the next save writes to their zones' files.
    /// Should some not be readable, nothing that never synced goes out until everything is fetched again and applied,
    /// since any zone may lack the bases that would say what it already holds.
    private func adoptEarlierRecords(from data: Data) {
        guard let earlier = try? JSONDecoder().decode(EarlierSyncRecords.self, from: data) else {
            return
        }
        for (zone, records) in earlier.byZone where zones[zone] == nil {
            zones[zone] = records
            dirtyZones.insert(zone)
            isDirty = true
        }
        if earlier.isDamaged {
            SyncLog.logger.error("Some sync records couldn't be read; fetching everything again")
            state.needsRefetch = true
            state.wholeFetchApplied = false
            state.recordsLost = true
            isDirty = true
        }
    }

    /// Removes zone files other than those `names` names; what a damaged one was set aside as stays.
    private func removeZoneFiles(except names: [String: Int]) {
        let current = Set(names.map { "\($0.key).\($0.value).json" })
        for file in (try? FileManager.default.contentsOfDirectory(atPath: zonesDirectory.path)) ?? [] where !current.contains(file) {
            let parts = file.split(separator: ".")
            if parts.count == 3, parts[2] == "json", Int(parts[1]) != nil {
                try? FileManager.default.removeItem(at: zonesDirectory.appendingPathComponent(file))
            }
        }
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
        zones = [:]
        agreedFolders = [:]
        dirtyZones = []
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
