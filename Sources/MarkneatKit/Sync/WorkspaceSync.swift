import Foundation
import Observation

/// Syncs the iCloud workspaces and the shared settings through the transport (`CloudKitSyncTransport` in the app),
/// keeping each workspace's folder the source of truth on each Mac.
///
/// Outgoing, a change made here (seen by FSEvents, the registry, or the settings store) waits `localChangeDelay` so a
/// burst goes out together, then each workspace's folder is compared, item by item, against what was last synced
/// (`SyncBaseStore`), and what differs is queued; records are built only as they're sent. Incoming, a zone is applied
/// once its fetch completes: a file changed on both sides merges by lines (`LineMerge`) or keeps the other version as a
/// conflict copy, and a file with edits not yet saved waits for them.
@MainActor
@Observable
public final class WorkspaceSync {
    public internal(set) var status: SyncStatus = .off
    /// What went wrong with particular items, in words for Settings.
    public internal(set) var issues: [String] = []
    /// Workspaces another Mac deleted, waiting for the person to confirm here (`confirmDeletion(of:_:)`).
    public internal(set) var awaitingConfirmation: [WorkspaceID] = []
    /// Workspaces that stay on this Mac and no longer sync.
    public internal(set) var detachedWorkspaces: Set<WorkspaceID> = []

    @ObservationIgnored let registry: InternalWorkspaceRegistry
    @ObservationIgnored let settings: SettingsStore
    @ObservationIgnored weak var host: (any WorkspaceSyncHost)?
    @ObservationIgnored let transport: any SyncTransport
    @ObservationIgnored let directory: URL
    @ObservationIgnored let trash: any FileTrashing
    /// This Mac's name, which a conflict copy of its version is named for on other Macs.
    @ObservationIgnored let macName: String
    @ObservationIgnored let monitorFactory: WorkspaceChangeMonitorFactory?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let sleep: @Sendable (Duration) async throws -> Void
    /// `WelcomeTemplate.versions`, or the templates a test stands in for releases.
    @ObservationIgnored let welcomeTemplates: [String]
    @ObservationIgnored var store: SyncBaseStore?
    /// Called when sync turns itself off (its iCloud data was deleted or reset), so the setting can follow.
    @ObservationIgnored public var onStop: ((SyncStopReason) -> Void)?

    /// How long sync waits after a change made here, so a burst of edits goes out together.
    static let localChangeDelay: Duration = .seconds(2)

    @ObservationIgnored var monitor: (any WorkspaceChangeMonitor)?
    /// Workspaces changed here since they were last compared.
    @ObservationIgnored var dirtyWorkspaces: Set<WorkspaceID> = []
    /// Whether comparing what changed here queued anything since a sync last began (`queueLocal`).
    @ObservationIgnored var localChangesQueued = false
    @ObservationIgnored var scheduledSync: Task<Void, Never>?
    /// Zone deletions of the fetch under way, judged together once it finishes.
    @ObservationIgnored var heldZoneDeletions: [(SyncZone, SyncZoneDeletionReason)] = []
    /// The zones the fetch under way has delivered, so a whole one can tell which zones are gone.
    @ObservationIgnored var deliveredZones: Set<SyncZone> = []
    /// Whether a refetch was asked for since the current fetch began, so finishing a whole one keeps the request.
    @ObservationIgnored var refetchRaised = false
    /// Whether a whole fetch left something to fetch again, which another won't fix before a relaunch or Sync Now.
    @ObservationIgnored var wholeFetchFellShort = false
    /// What each record out for saving held, to record as agreed once it's saved.
    @ObservationIgnored var sent: [SyncRecordID: SentRecord] = [:]
    /// When the last fetch sync asked for began: a deletion made before then goes out (`mayGoOut`), since that fetch
    /// brought any edit another Mac made to the file, which wins over it. The engine's own fetches don't count: one may
    /// have begun before the deletion.
    @ObservationIgnored var lastFetchStarted: Date = .distantPast
    /// Whether a fetch failed since sync's own last began (`transportFetchFailed`), so it can't open the deletion gate.
    @ObservationIgnored var fetchFailed = false
    /// Another Mac's changes to files open with unsaved edits, applied once those are saved.
    @ObservationIgnored var held: [SyncRecordID: SyncRecord] = [:]
    /// Counts each zone's applied changes, so a listing of its folder made meanwhile is made again (`reconcile(_:)`).
    @ObservationIgnored var appliedGeneration: [SyncZone: Int] = [:]
    /// Workspaces whose deletion here waits for sync to stop applying changes to them.
    @ObservationIgnored var removing: Set<WorkspaceID> = []
    /// Whether `start` ran with no `stop` or server reset since; nothing reconnects or syncs otherwise.
    @ObservationIgnored var isRunning = false
    /// Counts connections, so one that a stop or another connection replaced while it awaited gives up.
    @ObservationIgnored var connection = 0
    /// Whether the next connection fetches everything again (`start(refetching:)`).
    @ObservationIgnored var refetchesOnConnect = false
    /// Whether the transport runs for the account `store` is for.
    @ObservationIgnored var isTransportStarted = false
    /// Whether reading the account failed, rather than finding none signed in, so Sync Now tries again.
    @ObservationIgnored var needsReconnect = false
    /// Records whose sending merely failed, which iCloud drops rather than retrying, to send again on Sync Now, or each
    /// in a zone that failed to save once it saves.
    @ObservationIgnored var failedSends: Set<SyncRecordID> = []
    /// Zones whose save failed, with why, so a record refused for want of one waits for Sync Now or the zone's save, and
    /// says so.
    @ObservationIgnored var failingZones: [SyncZone: String] = [:]
    /// Whether a sync runs, and whether another was asked for meanwhile, which it runs next rather than alongside.
    @ObservationIgnored var isSyncing = false
    @ObservationIgnored var syncAsked: (retryingFailures: Bool, asked: Bool) = (false, false)

    init(
        registry: InternalWorkspaceRegistry,
        settings: SettingsStore,
        host: (any WorkspaceSyncHost)?,
        transport: any SyncTransport,
        directory: URL,
        trash: any FileTrashing,
        macName: String,
        monitorFactory: WorkspaceChangeMonitorFactory?,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        welcomeTemplates: [String] = WelcomeTemplate.versions
    ) {
        self.registry = registry
        self.settings = settings
        self.host = host
        self.transport = transport
        self.directory = directory
        self.trash = trash
        self.macName = macName
        self.monitorFactory = monitorFactory
        self.now = now
        self.sleep = sleep
        self.welcomeTemplates = welcomeTemplates
    }

    var syncsWorkspaces: Bool {
        settings.settings.syncsWorkspaces
    }

    var syncsSettings: Bool {
        settings.settings.syncsSettings
    }

    /// `SyncBaseStore.State.clockSkew`.
    var clockSkew: TimeInterval {
        store?.state.clockSkew ?? 0
    }

    /// Asks for everything to be fetched again as soon as a sync can, for a new reason, which a whole fetch that fell
    /// short before mustn't hold up.
    func requestRefetch() {
        refetchAfterFailure()
        wholeFetchFellShort = false
    }

    /// Asks for a refetch because something fetched couldn't be applied; repeated failures wait for Sync Now.
    func refetchAfterFailure() {
        if store?.state.needsRefetch == false {
            SyncLog.logger.info("Asked for everything to be fetched again")
        }
        store?.update { $0.needsRefetch = true }
        refetchRaised = true
    }

    // MARK: - Starting and stopping

    /// Whether `start()` ran with no `stop()` since.
    public var isStarted: Bool {
        isRunning
    }

    /// Signs in to the transport's account and syncs everything in scope; `refetching` fetches it all again, as after
    /// sync was off, when what it fetched may have skipped what a toggle left out.
    public func start(refetching: Bool = false) async {
        guard !isRunning else {
            return
        }
        isRunning = true
        refetchesOnConnect = refetching
        registry.onLocalChange = { [weak self] change in
            self?.registryChanged(change)
        }
        settings.onLocalChange = { [weak self] in
            self?.settingsChanged()
        }
        monitor = monitorFactory?(registry.directory) { [weak self] events in
            self?.filesChanged(events)
        }
        transport.delegate = self
        await connect()
    }

    /// Stops listening, keeping both copies of everything.
    public func stop() {
        halt()
        status = .off
    }

    /// Stops listening to this Mac and the transport, and ends any connection still awaiting.
    func halt() {
        isRunning = false
        connection += 1
        registry.onLocalChange = nil
        settings.onLocalChange = nil
        monitor?.stop()
        monitor = nil
        scheduledSync?.cancel()
        scheduledSync = nil
        transport.delegate = nil
        flush()
        store = nil
        // Nothing can act on these until sync runs again, which finds them anew.
        issues = []
        publishChoices()
    }

    /// What to sync changed, as a toggle in Settings: everything is fetched again, since what the other toggle's zones
    /// held was skipped meanwhile, and everything this Mac holds is compared again.
    public func optionsChanged() async {
        guard isRunning else {
            return
        }
        guard store != nil else {
            // Not connected yet, as while signed out: the connection that comes fetches everything.
            refetchesOnConnect = true
            return
        }
        requestRefetch()
        await reconcileEverything()
        await syncNow()
    }

    /// Opens the signed-in account's state, or pauses when the account isn't the one this Mac last synced with, until the
    /// person makes `choice`.
    func connect(choosing choice: AccountChoice? = nil) async {
        guard isRunning else {
            return
        }
        connection += 1
        let attempt = connection
        dropConnection()
        let account: String?
        do {
            account = try await transport.accountID()
        } catch {
            SyncLog.logger.error("Couldn't read the iCloud account")
            if attempt == connection {
                needsReconnect = true
                status = .failed("Markneat couldn't reach iCloud. It tries again with the next sync.")
            }
            return
        }
        guard attempt == connection else {
            return
        }
        guard let account else {
            SyncLog.logger.notice("Signed out of iCloud")
            status = .signedOut
            return
        }
        let folder = SyncBaseStore.folderName(for: account)
        if let last = lastAccountFolder(), last != folder, choice == nil {
            SyncLog.logger.notice("Another iCloud account than the last to sync here; waiting for a choice")
            status = .accountChanged
            return
        }
        let store = SyncBaseStore(directory: directory, account: account)
        if choice != nil {
            // Coming back to an account this Mac synced before, what it knew of it is stale: whatever was set aside since
            // would go out as deleted. Forgotten, this syncs as a first sync, backing up and merging by content.
            store.reset(keepingChoices: true)
        }
        self.store = store
        status = .syncing
        removeStaging()
        guard await prepare(store, choosing: choice, attempt: attempt) else {
            return
        }
        // Only now: a quit before the choice is carried out (a backup, setting workspaces aside) asks it again.
        rememberAccountFolder(folder)
        publishChoices()
        await begin(store, attempt: attempt)
    }

    /// Starts the transport from what `store` kept, picks up where it left off, and syncs, unless another connection
    /// replaces `attempt` meanwhile.
    private func begin(_ store: SyncBaseStore, attempt: Int) async {
        await transport.start(with: store.state.transportState)
        guard attempt == connection else {
            return
        }
        isTransportStarted = true
        await resume(store)
        guard attempt == connection else {
            return
        }
        await syncNow()
    }

    /// Backs up what's here before an account's first sync, and sets it aside when starting fresh; `false` when another
    /// connection replaced `attempt` meanwhile.
    private func prepare(_ store: SyncBaseStore, choosing choice: AccountChoice?, attempt: Int) async -> Bool {
        if store.isFirstSync {
            SyncLog.logger.notice("First sync for this account: backing up the workspaces")
            await backUp(into: store.directory.appendingPathComponent(SyncBaseStore.backupFolderName, isDirectory: true))
            guard attempt == connection else {
                return false
            }
            store.update { $0.backedUp = true }
            store.save()
        }
        if choice == .startFresh {
            await setAsideForNewAccount()
        }
        return attempt == connection
    }

    /// Forgets the connection in use, so nothing of a previous account's applies to the next, and nothing syncs until
    /// one is made.
    private func dropConnection() {
        flush()
        store = nil
        transport.stop()
        isTransportStarted = false
        heldZoneDeletions = []
        deliveredZones = []
        refetchRaised = false
        wholeFetchFellShort = false
        removeAllStaged()
        lastFetchStarted = .distantPast
        held = [:]
        needsReconnect = false
        failedSends = []
        failingZones = [:]
        issues = []
        awaitingConfirmation = []
        detachedWorkspaces = []
    }

    /// Picks up where `store` left off: what a newer version wrote is fetched again once this one is newer than when it
    /// was held back, deletions made here outlive the queue they were in, and everything changed meanwhile is queued.
    private func resume(_ store: SyncBaseStore) async {
        if refetchesOnConnect {
            refetchesOnConnect = false
            requestRefetch()
        }
        if let deferredAt = store.state.deferredAt, deferredAt < SyncBaseStore.version {
            store.update { state in
                state.deferred = []
                state.settingsDeferred = false
                state.deferredAt = nil
            }
            requestRefetch()
        }
        transport.enqueue(store.state.outgoingTombstones.sorted { $0.rawValue < $1.rawValue }.map { .save(.tombstone($0)) })
        transport.enqueue(store.state.outgoingZoneDeletions.sorted { $0.rawValue < $1.rawValue }.map { .deleteZone(.workspace($0)) })
        await reconcileEverything()
    }

    /// Fetches what changed, then sends what's queued, including anything the fetch merged. Fetching first matters for
    /// deletions, which the server applies whatever version it holds: an edit another Mac made to a file deleted here
    /// arrives, and beats the deletion, before the deletion goes out.
    ///
    /// One asked for while another runs runs right after it, once however often it was asked for.
    public func syncNow(retryingFailures: Bool = false) async {
        guard !isSyncing else {
            syncAsked = (syncAsked.retryingFailures || retryingFailures, true)
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        var retrying = retryingFailures
        repeat {
            syncAsked = (false, false)
            await syncOnce(retryingFailures: retrying)
            retrying = syncAsked.retryingFailures
        } while syncAsked.asked
    }

    private func syncOnce(retryingFailures: Bool) async {
        guard let store else {
            // Signing in while Markneat was open may have gone unnoticed, so this looks again.
            if isRunning, needsReconnect || status == .signedOut {
                await connect()
            }
            return
        }
        // Mid-connection, as during a first sync's backup, there's nothing to fetch with yet.
        guard canSync, isTransportStarted else {
            return
        }
        if retryingFailures {
            wholeFetchFellShort = false
        }
        let attempt = connection
        status = .syncing
        // This sync sends whatever was queued so far.
        localChangesQueued = false
        SyncLog.logger.info("Syncing\(retryingFailures ? ", retrying failures" : "", privacy: .public)")
        guard await fetch(into: store, attempt: attempt) else {
            return
        }
        retryHeld()
        if retryingFailures {
            resendFailures()
        }
        await transport.sendChanges()
        guard attempt == connection else {
            return
        }
        store.save()
        if case .syncing = status {
            status = store.state.needsRefetch
                ? .failed("Some changes from another Mac couldn't be applied yet. Sync Now tries again.")
                : .upToDate(now())
        }
        SyncLog.logger.info("Sync ended: \(self.status.logKind, privacy: .public)")
    }

    /// Fetches, refetching whole first when asked, and once more should this fetch ask again. `false` when a stop or
    /// another connection replaced `attempt` meanwhile.
    private func fetch(into store: SyncBaseStore, attempt: Int) async -> Bool {
        for _ in 0..<2 {
            let refetching = store.state.needsRefetch && !wholeFetchFellShort
            if refetching {
                SyncLog.logger.notice("Fetching everything again")
                transport.resetState()
            }
            refetchRaised = false
            let started = now()
            fetchFailed = false
            await transport.fetchChanges()
            guard attempt == connection else {
                return false
            }
            // A fetch that failed brought nothing, so a deletion made before it still waits for one that succeeds.
            if !fetchFailed {
                lastFetchStarted = max(lastFetchStarted, started)
            }
            // A refetch that didn't settle what it was for waits for Sync Now rather than repeating on every sync.
            if refetching, refetchRaised || store.state.needsRefetch {
                wholeFetchFellShort = true
            }
            guard store.state.needsRefetch, !wholeFetchFellShort else {
                break
            }
        }
        return true
    }

    var canSync: Bool {
        switch status {
        case .accountChanged, .stopped, .unavailable, .signedOut:
            false
        case .off, .syncing, .upToDate, .failed:
            true
        }
    }

    /// Markneat came to the front: macOS delivers CloudKit's pushes lazily to an app in the background, so this syncs.
    public func setActive(_ active: Bool) async {
        guard active, isRunning else {
            return
        }
        await syncNow()
    }

    /// Adds `issue` for Settings once, however often it recurs.
    func report(_ issue: String) {
        if !issues.contains(issue) {
            issues.append(issue)
        }
    }

    /// Shows a failure in Settings, unless sync is paused for a choice that saying so would hide.
    func reportFailure(_ message: String) {
        switch status {
        case .accountChanged, .stopped, .off, .unavailable, .signedOut:
            break
        case .syncing, .upToDate, .failed:
            status = .failed(message)
        }
    }

    /// Writes what sync keeps on this Mac; Markneat calls it as it quits. Changes held for unsaved edits are fetched
    /// again next time, since they're kept only in memory.
    public func flush() {
        if !held.isEmpty {
            store?.update { $0.needsRefetch = true }
        }
        store?.save()
    }

    /// Mirrors the choices `store` keeps, for Settings.
    func publishChoices() {
        awaitingConfirmation = store?.state.awaitingConfirmation ?? []
        detachedWorkspaces = store?.state.detached ?? []
    }
}

/// What a record out for saving held, recorded as agreed once the server takes it.
struct SentRecord {
    var base: SyncBaseStore.Base
    /// A text file's content, kept for merging (`SyncBaseStore.setBaseContent`).
    var baseContent: Data?
    /// The copy an asset was sent from, removed once the send ends.
    var staged: URL?
}
