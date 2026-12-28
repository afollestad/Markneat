import Foundation

/// The notes other people share with this account, synced through the shared database into the workspaces where each
/// sits (`SharePlacement`): a note and the media whose `parent` it is, at the same paths relative to the note's folder
/// as its owner keeps them. Their files are claimed (`SyncClaimSource`), so `WorkspaceSync`, which owns this, never sends
/// them as this account's own.
///
/// Kept in a store of its own under the sync folder's `Shared/`, out of reach of the private store's resets: its bases
/// name each record's path in its owner's workspace, and its entries where the file is here.
@MainActor
final class SharedNotesSync {
    unowned let sync: WorkspaceSync
    let transport: any SyncTransport
    var store: SyncBaseStore?
    /// The last account's, loaded before the account is read (`readReceivedPaths()`).
    var waitingStore: SyncBaseStore?
    /// Whether the transport runs for `store`'s account.
    var isStarted = false
    /// Records waiting for unsaved edits, a write that failed, their note to be placed, or the note that roots them.
    var held = HeldRecords() {
        didSet { store?.noteHeld(held) }
    }
    /// Records from a newer Markneat the fetches skipped, each to the note that roots it.
    var newer: [SyncRecordID: SyncRecordID] = [:]
    /// The zones the fetch under way delivered, so a whole one can tell which are gone; cleared only as one ends, since
    /// sync's fetch joins one the engine began, whose zones may have arrived before it.
    var deliveredZones: Set<SyncZone> = []
    /// Whether a note no Mac placed yet may be placed now (`fetch(placing:)`).
    var mayPlace = false
    /// Whether a whole fetch applied since records were lost, so only what it held back keeps claims unknown (`settleLoss`).
    var lossAwaitsHeld = false
    /// Whether the last whole fetch left a refetch asked for during it, which another may not settle either (`waits`).
    var refetchFellShort = false
    /// Whether something asked for a whole fetch since the fetch under way began, which that fetch can't have served.
    var refetchAsked = false
    /// Whether the fetch under way failed.
    var fetchFailed = false
    /// The workspaces the person picked for notes they accepted here, until each note arrives (`place`).
    var chosen: [SyncRecordID: WorkspaceID] = [:]
    /// Those of `chosen` as this account's own fetch began: one chosen since may yet meet a leave that fetch missed.
    var chosenBeforeFetch: Set<SyncRecordID> = []
    /// What each save under way carries, until its result.
    var sent: [SyncRecordID: SharedSend] = [:]
    /// Files whose change the share refused, whose owner's version comes again over them (`refuse`).
    var refused: Set<SyncRecordID> = []
    /// The digests whose save failed, sent again once the file changes or on Sync Now.
    var failedSends: [SyncRecordID: String] = [:]
    /// Saves whose result never came, so their version may yet come back from the server as another's would.
    var unconfirmed: [SyncRecordID: [UnconfirmedSave]] = [:]
    /// Whether a note's files are moving to another place, told of as each moves: their entries change before its place does.
    var isRelocating = false
    /// Images claimed for shared notes, kept while they're written (`takeImports`).
    let imports = SharedImports()

    init(sync: WorkspaceSync, transport: any SyncTransport) {
        self.sync = sync
        self.transport = transport
    }

    /// The folder in sync's that holds what the shared database's stores keep.
    nonisolated static let folderName = "Shared"

    var directory: URL {
        sync.directory.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    /// Opens `account`'s store. What a newer Markneat wrote, or records a damaged file lost, are fetched again whole.
    func open(account: String) {
        let folder = SyncBaseStore.folderName(for: account)
        let store = waitingStore.flatMap { $0.directory.lastPathComponent == folder ? $0 : nil }
            ?? SyncBaseStore(directory: directory, folder: folder)
        waitingStore = nil
        if store.state.recordsLost || (store.state.deferredAt ?? .max) < SyncBaseStore.version {
            store.update { state in
                state.needsRefetch = true
                state.deferredAt = nil
            }
        }
        store.refetchHeld()
        self.store = store
    }

    /// Starts the transport for `account` from what the store kept. Only the private transport hears account changes,
    /// which reconnect both.
    func start(account: String) async {
        guard let store else {
            return
        }
        transport.delegate = self
        await transport.start(with: store.state.transportState, account: account)
        isStarted = store === self.store
    }

    func close() {
        store?.save()
        transport.stop()
        transport.delegate = nil
        sync.activity.shared = false
        store = nil
        isStarted = false
        held = HeldRecords()
        newer = [:]
        deliveredZones = []
        lossAwaitsHeld = false
        refetchFellShort = false
        removeAllStaged()
        refused = []
        failedSends = [:]
        unconfirmed = [:]
        _ = imports.take()
        publishReceivedNotes()
    }

    /// Fetches the shared database, whole when the store asks, then applies again what was held; `placing` lets a note
    /// no Mac placed yet be placed (`mayPlace`). Whether it fetched.
    @discardableResult
    func fetch(placing: Bool) async -> Bool {
        guard let store, isStarted, sync.syncsWorkspaces else {
            return false
        }
        if store.state.needsRefetch {
            SyncLog.logger.notice("Fetching shared notes again")
            transport.resetState()
        }
        relocateKeptApart()
        // A placement can arrive before the workspace it names.
        for root in placedRoots where sync.placement(of: root).map({ $0.workspace != placed(root)?.workspace }) == true {
            follow(root)
        }
        refetchAsked = false
        fetchFailed = false
        mayPlace = placing
        defer { mayPlace = false }
        await transport.fetchChanges()
        guard store === self.store else {
            return false
        }
        retryHeld()
        settleLoss()
        if placing {
            // `keepsPlacement`.
            chosen = chosen.filter { !chosenBeforeFetch.contains($0.key) || placed($0.key) == nil }
        }
        store.save()
        return !fetchFailed
    }

    /// Whether a sync would bring something here or send something; a whole fetch asked for counts only until one falls
    /// short of what asked for it.
    var waits: Bool {
        guard sync.syncsWorkspaces else {
            return false
        }
        let heldHere = held.records.values.contains { placed(heldRoot(of: $0)) != nil }
        return heldHere || store?.state.needsRefetch == true && !refetchFellShort || !owed().isEmpty
    }

    /// The note whose share holds `record`, as the record names it.
    func heldRoot(of record: SyncRecord) -> SyncRecordID {
        SyncRecordID(zone: record.id.zone, name: record.shareName != nil ? record.id.name : record.parent ?? "")
    }

    func requestRefetch() {
        store?.update { $0.needsRefetch = true }
        refetchAsked = true
    }

    func ownFetchBegins() {
        chosenBeforeFetch = Set(chosen.keys)
    }

    /// Puts the note `root` in `workspace` once it first arrives, unless another of the account's Macs placed it already.
    func place(_ root: SyncRecordID, in workspace: WorkspaceID) {
        chosen[root] = workspace
        rejoin(root)
    }

    /// Whether the person accepted `root`, held here, again since a private fetch last succeeded: a leave another Mac
    /// made before then, whose placement deletion comes now, mustn't take it.
    func keepsPlacement(of root: SyncRecordID) -> Bool {
        chosen[root] != nil && placed(root) != nil
    }

    /// The account took `root`'s share again, here or on another Mac, which a leave still going from here would undo.
    func rejoin(_ root: SyncRecordID) {
        if isLeavingShare(of: root) {
            // Its records were let go of here, and no fetch brings them again but a whole one.
            stopLeaving { $0 == root }
            requestRefetch()
        }
    }

    /// Where `root`'s files are on this Mac.
    func placed(_ root: SyncRecordID) -> SharePlacement? {
        store?.state.placed[SyncRecordID.placement(of: root).name]?.placement
    }

    func setPlaced(_ placement: SharePlacement?, of root: SyncRecordID) {
        guard case .shared(let owner, _) = root.zone else {
            return
        }
        let payload = placement.map {
            SyncPayloads.Placement(owner: owner, zone: root.zone.name, root: root.name, workspace: $0.workspace.rawValue, folder: $0.folder)
        }
        store?.update { $0.placed[SyncRecordID.placement(of: root).name] = payload }
    }

    /// The files this Mac holds in `workspace` for the notes placed there, as recorded, known or not (`claims`).
    func entries(in workspace: WorkspaceID) -> [SyncRecordID: SyncBaseStore.Entry] {
        var entries: [SyncRecordID: SyncBaseStore.Entry] = [:]
        for zone in store?.syncedZones ?? [] {
            for (id, entry) in store?.entries(in: zone) ?? [:] where root(of: id).flatMap(placed)?.workspace == workspace {
                entries[id] = entry
            }
        }
        return entries
    }

    /// The note whose share holds `id`, as agreed here: itself for a note, its `parent` for a medium.
    func root(of id: SyncRecordID) -> SyncRecordID? {
        guard let base = store?.base(id) else {
            return nil
        }
        if base.shareName != nil {
            return id
        }
        return base.parent.map { SyncRecordID(zone: id.zone, name: $0) }
    }

    /// Applies again what waited, as one more delivery of each zone's.
    private func retryHeld() {
        let waiting = held.records.values
        guard !waiting.isEmpty else {
            return
        }
        // Their downloaded copies stay until applied or dropped (`apply`).
        held = HeldRecords()
        for (zone, records) in Dictionary(grouping: waiting, by: \.id.zone).sorted(by: { $0.key.storageKey < $1.key.storageKey }) {
            apply(SyncFetchedZone(zone: zone, changed: records.sorted { $0.id < $1.id }, deleted: []))
        }
    }
}

extension SharedNotesSync: SyncTransportDelegate {
    func record(for id: SyncRecordID) -> SyncRecord? {
        outgoingRecord(for: id)
    }

    /// Only saves of files, and deletions of the shares this account leaves: a participant never writes a zone.
    func shouldSend(_ change: SyncPendingChange) -> Bool {
        switch change {
        case .save:
            store != nil && sync.syncsWorkspaces
        case .delete(let id):
            sync.syncsWorkspaces && leaveDeletions().contains(id)
        case .saveZone, .deleteZone:
            false
        }
    }

    func agreedChangeTag(for id: SyncRecordID) -> String? {
        store?.base(id)?.changeTag
    }

    func syncedRecordIDs(in zone: SyncZone) -> Set<SyncRecordID> {
        Set(store?.baseIDs(in: zone) ?? [])
    }

    func transport(didFetch zone: SyncFetchedZone) {
        SyncLog.logger.info("Fetched \(zone.logSummary, privacy: .public)")
        // Delivered, it exists, applied or not: a whole fetch ending once workspaces sync again keeps its shares.
        deliveredZones.insert(zone.zone)
        guard takesChanges else {
            held.discardStaged(zone.changed)
            noteLost(zone.deleted)
            return
        }
        apply(zone)
        // At once: a file written but not recorded as claimed would be taken for this account's own at the next launch.
        store?.save()
    }

    func transport(didDeleteZone zone: SyncZone, reason: SyncZoneDeletionReason) {
        SyncLog.logger.notice("A shared zone left the shared database")
        if takesChanges {
            claimsChanged(in: loseShares(in: zone))
        } else {
            noteLost(store?.baseIDs(in: zone) ?? [])
        }
    }

    func transportDidFinishFetching(wasWhole: Bool) {
        SyncLog.logger.info("Shared fetch finished\(wasWhole ? " (whole)" : "", privacy: .public)")
        if takesChanges {
            finishFetching(wasWhole: wasWhole)
        } else {
            deliveredZones = []
        }
    }

    /// Whether what's fetched applies now: the engine fetches on its own too, as on a push, while workspaces don't sync,
    /// and what it brought then is fetched again whole once they do.
    private var takesChanges: Bool {
        guard sync.syncsWorkspaces else {
            requestRefetch()
            return false
        }
        return store != nil
    }

    func transport(didSend results: [SyncSendResult]) {
        handleSent(results)
    }

    func transportFetchFailed(_ message: String, lostChanges: Bool, offline: Bool) {
        SyncLog.logger.error("Shared fetch failed: \(message, privacy: .public)")
        deliveredZones = []
        fetchFailed = true
        if lostChanges {
            requestRefetch()
        }
    }

    func transport(didUpdateState state: Data) {
        store?.update { $0.transportState = state }
    }

    func transportAccountDidChange() {}

    func transportWantsSync() {
        sync.transportWantsSync()
    }

    func transportWillFetchOnItsOwn() {}

    func transport(isActive: Bool) {
        sync.activity.shared = isActive
    }
}

extension SharedNotesSync: SyncClaimSource {
    /// Unknown everywhere once records were lost until a whole fetch applies, then where a record it held back may have
    /// a file (`settleLoss`).
    func claims(in workspace: WorkspaceID) -> [SyncRecordID: SyncBaseStore.Entry]? {
        guard let store else {
            return nil
        }
        takeImports()
        if store.state.recordsLost, !lossAwaitsHeld || workspacesAwaitingHeld().contains(workspace) {
            return nil
        }
        return entries(in: workspace)
    }

    /// A file not found stays claimed at its path, so one put back there is taken for it (`isMissing`), and the next fetch, whole,
    /// brings its version again to write, but for a detached one's, which no fetch may bring.
    func claimsFound(_ found: [SyncRecordID: SyncBaseStore.Entry?], in workspace: WorkspaceID, movedHere: Bool) {
        guard let store else {
            return
        }
        var touched: Set<SyncRecordID> = []
        for (id, entry) in found {
            if let entry {
                store.setEntry(id, entry)
                if let root = root(of: id) {
                    touched.insert(root)
                }
            } else if let root = root(of: id), isDetached(root) {
                letGo(id, of: root, in: workspace)
            } else if isNew(id) {
                // Never sent: let go only once its file is gone, as a listing made before its write finished misses it.
                let folder = sync.registry.intactDirectory(for: workspace)
                if let path = store.entry(id)?.path, let folder, !FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path) {
                    store.setEntry(id, nil)
                    store.removeBase(id)
                }
            } else {
                if var entry = store.entry(id), entry.isMissing != true {
                    entry.isMissing = true
                    store.setEntry(id, entry)
                }
                guard let base = store.base(id), base.changeTag != nil else {
                    continue
                }
                // Asked once: one a whole fetch can't write again, as outside its note's folder now, would ask at every compare.
                if base.shareName != nil, let path = store.entry(id)?.path {
                    sync.report("“\((path as NSString).lastPathComponent)” is shared with you, so it comes back from iCloud. To remove it, "
                        + "choose Leave Shared Note.")
                }
                store.forgetChangeTag(of: id)
                requestRefetch()
                refetchFellShort = false
            }
        }
        followMovedNotes(touched, in: workspace, placing: movedHere)
        publishReceivedNotes()
    }

    /// Notes moved with their files, as in a folder moved here or in Finder: where their files go follows them, on each
    /// of the account's Macs. Not one moved alone, which the account's other Macs would take its files along with. The
    /// account's placement only once sync's call is done, as this one may call none of it, and only `placing`: following
    /// another Mac's move, the placement it sent goes over this one's, or a later move it made would be undone.
    private func followMovedNotes(_ roots: Set<SyncRecordID>, in workspace: WorkspaceID, placing: Bool) {
        var moved: [SyncRecordID: SharePlacement] = [:]
        for root in roots {
            // Ignoring case, as the volume does: a relocation here can't follow a case-only rename, and would undo it.
            guard let placed = placed(root), placed.workspace == workspace, let note = store?.entry(root)?.path,
                  case let folder = (note as NSString).deletingLastPathComponent, placed.folder.lowercased() != folder.lowercased() else {
                continue
            }
            let together = relativePaths(of: root).allSatisfy { id, path in
                let there = folder.isEmpty ? path : folder + "/" + path
                return store?.entry(id).map { $0.path.lowercased() == there.lowercased() } ?? true
            }
            if together {
                moved[root] = SharePlacement(workspace: workspace, folder: folder)
            }
        }
        for (root, placement) in moved {
            setPlaced(placement, of: root)
        }
        guard placing, !moved.isEmpty else {
            return
        }
        Task { @MainActor [weak self] in
            for (root, placement) in moved.sorted(by: { $0.key < $1.key }) where self?.placed(root) == placement {
                self?.sync.setPlacement(placement, of: root)
            }
        }
    }
}
