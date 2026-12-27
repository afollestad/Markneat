import Foundation
import Observation

/// Syncs the iCloud workspaces and the shared settings through the transport (`CloudKitSyncTransport` in the app),
/// keeping each workspace's folder the source of truth on each Mac.
///
/// Outgoing, a change made here (seen by the change monitor, the registry, or the settings store) waits `localChangeDelay` so a
/// burst goes out together, then each workspace's folder is compared, item by item, against what was last synced
/// (`SyncBaseStore`), and what differs is queued; records are built only as they're sent. Incoming, a zone is applied
/// once its fetch completes: a file changed on both sides merges by lines (`LineMerge`) or keeps the other version as a
/// conflict copy, and a file with edits not yet saved waits for them.
@MainActor
@Observable
public final class WorkspaceSync {
    public internal(set) var status: SyncStatus = .off {
        didSet { activity.statusChanged(status) }
    }
    /// What went wrong with particular items, in words for Settings.
    public internal(set) var issues: [String] = []
    /// Workspaces another Mac deleted, waiting for the person to confirm here (`confirmDeletion(of:_:)`).
    public internal(set) var awaitingConfirmation: [WorkspaceID] = []
    /// Deletions made here that would stop sharing, waiting for the person (`answer(_:stopSharing:)`).
    public internal(set) var stopSharingQuestions: [StopSharingQuestion] = []
    /// Workspaces that stay on this Mac and no longer sync.
    public internal(set) var detachedWorkspaces: Set<WorkspaceID> = []
    /// The notes this person shares, by workspace and path relative to its folder.
    public internal(set) var sharedNotes: [WorkspaceID: [String: ShareAudience]] = [:]
    /// The notes other people share with this account, by the workspace and path they're placed at here.
    public internal(set) var receivedNotes: [WorkspaceID: [String: ReceivedNote]] = [:]
    /// The paths of those last known here, until the account is read, as while offline (`isReceivedNote(at:in:)`).
    var lastReceivedPaths: [WorkspaceID: Set<String>] = [:]
    /// Each of `sharedNotes`' latest edits, newest first, kept apart so an edit doesn't redraw everything that reads which
    /// notes are shared.
    public internal(set) var sharedNoteEdits: [WorkspaceID: [String: [ShareEdit]]] = [:]
    /// Each of `receivedNotes`' latest edits, as `sharedNoteEdits`.
    public internal(set) var receivedNoteEdits: [WorkspaceID: [String: [ShareEdit]]] = [:]

    @ObservationIgnored let registry: InternalWorkspaceRegistry
    @ObservationIgnored let settings: SettingsStore
    @ObservationIgnored let notesLock: NotesLockStore?
    @ObservationIgnored weak var host: (any WorkspaceSyncHost)?
    @ObservationIgnored let transport: any SyncTransport
    @ObservationIgnored let directory: URL
    @ObservationIgnored let trash: any FileTrashing
    /// This device's name, which a conflict copy of its version is named for.
    @ObservationIgnored let deviceName: String
    @ObservationIgnored let personName: String?
    @ObservationIgnored let monitorFactory: WorkspaceChangeMonitorFactory?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let sleep: @Sendable (Duration) async throws -> Void
    /// `WelcomeTemplate.versions`, or the templates a test stands in for releases.
    @ObservationIgnored let welcomeTemplates: [String]
    /// Every rewrite Markneat makes of a note's links, which stay whosever they were (`SharedLinks`).
    @ObservationIgnored let rewrites: RewriteExpectations?
    @ObservationIgnored var store: SyncBaseStore?
    /// Called when sync turns itself off (its iCloud data was deleted or reset), so the setting can follow.
    @ObservationIgnored public var onStop: ((SyncStopReason) -> Void)?
    @ObservationIgnored public let activity = SyncActivity()

    /// How long sync waits after a change made here, so a burst of edits goes out together.
    static let localChangeDelay: Duration = .seconds(2)

    @ObservationIgnored var monitor: (any WorkspaceChangeMonitor)?
    /// Hears of moves made under the workspaces' folder while sync runs, outside the background (`startHearingMoves`).
    @ObservationIgnored var movePresenter: WorkspaceMovePresenter?
    @ObservationIgnored var hearingMoves: Task<Void, Never>?
    /// Counts the moves heard (`itemMoved`), which arrive in their own time, for a test to await.
    var movesHeard = 0
    /// Workspaces changed here since they were last compared.
    @ObservationIgnored var dirtyWorkspaces: Set<WorkspaceID> = []
    /// Whether comparing what changed here queued anything since a sync last began (`queueLocal`).
    @ObservationIgnored var localChangesQueued = false
    @ObservationIgnored var scheduledSync: Task<Void, Never>?
    /// Zone deletions of the fetch under way, judged together once it finishes.
    @ObservationIgnored var heldZoneDeletions: [(SyncZone, SyncZoneDeletionReason)] = []
    /// The zones the fetch under way has delivered, so a whole one can tell which zones are gone.
    @ObservationIgnored var deliveredZones: Set<SyncZone> = []
    /// The workspaces the fetch under way held because their folders were away (`holdAway`), held still at its end
    /// whatever their folders are by then, so what it skipped comes again.
    @ObservationIgnored var heldAway: Set<WorkspaceID> = []
    /// Whether a refetch was asked for since the current fetch began, so finishing a whole one keeps the request.
    @ObservationIgnored var refetchRaised = false
    /// Whether one of those asks gave a new reason (`requestRefetch`), as workspaces turned on partway, which the fetch
    /// under way can't have served: it isn't counted as falling short, so the refetch runs right after it, or once the
    /// network is back should it have cut that fetch short (`refetchHeldOffline`).
    @ObservationIgnored var refetchAskedAnew = false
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
    /// Whether one of that fetch's failures was for the network, and whether one was for anything else
    /// (`transportFetchFailed`).
    @ObservationIgnored var fetchWentOffline = false
    @ObservationIgnored var fetchFailedOtherwise = false
    /// The failure a fetch showed this sync (`transportFetchFailed`), which a refetch after it clears, unlike one sending
    /// showed.
    @ObservationIgnored var fetchFailureShown: String?
    /// When the network last failed a fetch, or a save or deletion of Notes' Welcome, a whole send, or a zone's deletion:
    /// Welcome's agreed save waits for a fetch the network didn't cut begun since (`lastFetchReached`, `mayGoOut`), as
    /// the engine would otherwise retry it before fetching once the network is back.
    @ObservationIgnored var lastCutOff: Date = .distantPast
    /// When the latest fetch pass of this connection that the network didn't cut began: one that reached iCloud, though
    /// another failure may have cut it short. Welcome's agreed save waits for one begun since its edit and `lastCutOff`.
    @ObservationIgnored var lastFetchReached: Date = .distantPast
    /// The edit of Welcome a sync last asked for another to send, as one merged during it (`syncOnce`).
    @ObservationIgnored var welcomeResyncAskedFor: Date?
    /// Whether a refetch owed after the network cut a fetch short waits for a fetch that reaches iCloud, as once the
    /// network is back, to go in that sync, rather than for Sync Now (`settle(refetching:startedAt:in:)`); syncs meanwhile
    /// don't try it.
    @ObservationIgnored var refetchHeldOffline = false
    /// Whether the engine began a fetch of its own while a sync ran (`transportWillFetchOnItsOwn`), decided at that sync's
    /// end, once it's known whether anything waits for the network.
    @ObservationIgnored var engineFetchedWhileSyncing = false
    /// How many refetches in a row the network cut short: a second, as on a link that keeps dropping, waits for Sync Now
    /// rather than fetching everything again at each return.
    @ObservationIgnored var refetchesCutShort = 0
    @ObservationIgnored var held = HeldRecords()
    /// Set before `start`: a compare without it takes claimed files for this Mac's own, which then never become claimed.
    @ObservationIgnored var claimSource: (any SyncClaimSource)?
    /// Files another Mac sent that went beside a claimed one (`placeBesideClaim`), by where they go once it's let go.
    @ObservationIgnored var besideClaims: [SyncRecordID: BesideClaim] = [:]
    /// The notes other people share with this account, synced through their own transport.
    @ObservationIgnored var shared: SharedNotesSync?
    /// What each shared note showed when last read, and the share each medium it shows joins, by zone and record name
    /// (`WorkspaceSync+Sharing.swift`).
    @ObservationIgnored var sharedMedia: [SyncRecordID: SharedMedia] = [:]
    @ObservationIgnored var shareParents: [SyncZone: [String: String]] = [:]
    /// What the person let stop sharing as they moved it to the Trash here (`letTrashStopSharing`), by `StopSharingAnswer.id`.
    @ObservationIgnored var trashAnswers: [Int: TrashAnswer] = [:]
    @ObservationIgnored var lastTrashAnswer = 0
    /// Notes put back by an Undo whose deletions wait for the person again, not asked about before their zone's next
    /// compare takes them up (`keepAskingToStopSharing`).
    @ObservationIgnored var putBackNotes: Set<SyncRecordID> = []
    /// The copies each note's attempts to share it made, by its record, until one succeeds (`shareNote`).
    @ObservationIgnored var sharingCopies: [SyncRecordID: Set<URL>] = [:]
    /// Counts each zone's applied changes, the moves followed there (`itemMoved`), and changes to what's claimed there
    /// (`claimsChanged`), so a listing of its folder made meanwhile is made again (`reconcile(_:)`).
    @ObservationIgnored var appliedGeneration: [SyncZone: Int] = [:]
    /// Workspaces whose deletion here waits for sync to stop applying changes to them.
    @ObservationIgnored var removing: Set<WorkspaceID> = []
    /// Where shared notes the person moved were, by workspace, lowercased, till their folders go (`removeFoldersEmptied`).
    @ObservationIgnored var vacatedByMoves: [WorkspaceID: Set<String>] = [:]
    /// Workspaces whose withdrawal waits for a compare of their folder, showing what of them is still to go up (`isUp`).
    @ObservationIgnored var uncompared: Set<WorkspaceID> = []
    /// The issue saying why each workspace kept here no longer syncs, which Sync Again takes back.
    @ObservationIgnored var keptIssues: [WorkspaceID: String] = [:]
    /// The issue each workspace whose folder moved outside Markneat shows, dropped once its folder is back (`syncRoot`).
    @ObservationIgnored var movedIssues: [WorkspaceID: String] = [:]
    /// Whether `start` ran with no `stop` or server reset since; nothing reconnects or syncs otherwise.
    @ObservationIgnored var isRunning = false
    /// Cleared by `stopFollowingFiles()` until `enterForeground()`, even while stopped: a `start` meanwhile presents nothing.
    @ObservationIgnored var followsFiles = true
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
    /// Those waiting for the sync asked for meanwhile to end (`syncAndWait`); observed, so a test can wait for one.
    var syncWaiters: [CheckedContinuation<Void, Never>] = []
    /// Notes being received (`receive`), each waiting for a shared fetch to put it here or its sync to end.
    @ObservationIgnored var arrivals: [UUID: (root: SyncRecordID, waiter: CheckedContinuation<Void, Never>)] = [:]

    init(
        registry: InternalWorkspaceRegistry,
        settings: SettingsStore,
        notesLock: NotesLockStore? = nil,
        host: (any WorkspaceSyncHost)?,
        transport: any SyncTransport,
        directory: URL,
        trash: any FileTrashing,
        deviceName: String,
        personName: String? = nil,
        monitorFactory: WorkspaceChangeMonitorFactory?,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        welcomeTemplates: [String] = WelcomeTemplate.versions,
        sharedTransport: (any SyncTransport)? = nil,
        rewrites: RewriteExpectations? = nil
    ) {
        self.registry = registry
        self.settings = settings
        self.notesLock = notesLock
        self.host = host
        self.transport = transport
        self.directory = directory
        self.trash = trash
        self.deviceName = deviceName
        self.personName = personName
        self.monitorFactory = monitorFactory
        self.now = now
        self.sleep = sleep
        self.welcomeTemplates = welcomeTemplates
        self.rewrites = rewrites
        if let sharedTransport {
            let shared = SharedNotesSync(sync: self, transport: sharedTransport)
            self.shared = shared
            claimSource = shared
        }
    }

    /// What opens a locked note for the media it shows (`SharedMedia.read`).
    var keys: NoteKeyring? {
        rewrites?.keys
    }

    /// `SyncBaseStore.State.clockSkew`.
    var clockSkew: TimeInterval {
        store?.state.clockSkew ?? 0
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
        notesLock?.onLocalChange = { [weak self] in
            self?.notesLockChanged()
        }
        startWatchingFiles()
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
        notesLock?.onLocalChange = nil
        monitor?.stop()
        monitor = nil
        stopHearingMoves()
        scheduledSync?.cancel()
        scheduledSync = nil
        transport.delegate = nil
        // A transport without its delegate reports nothing more.
        activity.own = false
        flush()
        shared?.close()
        store = nil
        // Nothing can act on these until sync runs again, which finds them anew.
        issues = []
        keptIssues = [:]
        movedIssues = [:]
        publishChoices()
    }

    /// What to sync changed, as a toggle in Settings: everything is fetched again, since what the other toggle's zones
    /// held was skipped meanwhile, and everything this Mac holds is compared again.
    public func optionsChanged() async {
        guard isRunning else {
            return
        }
        shared?.publishReceivedNotes()
        guard let store else {
            // Not connected yet, as while signed out: the connection that comes fetches everything.
            refetchesOnConnect = true
            return
        }
        requestRefetch()
        // What a toggle left out comes only with this refetch, so it outlives a crash.
        store.save()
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
        shared?.readReceivedPaths()
        let account: String?
        do {
            account = try await transport.accountID()
        } catch {
            if attempt == connection {
                accountReadFailed(error)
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
        if let last = lastAccountFolder(), last != folder {
            // Before the backup and any merge.
            shared?.evict(folder: last)
        }
        let store = SyncBaseStore(directory: directory, account: account)
        // Before anything compares: its claims keep shared notes out of this sync.
        shared?.open(account: account)
        if choice != nil {
            // Coming back to an account this Mac synced before, what it knew of it is stale: whatever was set aside since
            // would go out as deleted. Forgotten, this syncs as a first sync, backing up and merging by content.
            store.reset(keepingChoices: true)
        }
        self.store = store
        takeAppPins()
        // Once the store says which workspaces sync.
        shared?.publishReceivedNotes()
        lastReceivedPaths = [:]
        status = .syncing
        removeStaging()
        guard await prepare(store, choosing: choice, attempt: attempt) else {
            return
        }
        // Only now: a quit before the choice is carried out (a backup, setting workspaces aside) asks it again.
        rememberAccountFolder(folder)
        publishChoices()
        await begin(store, account: account, attempt: attempt)
    }

    /// Starts the transport for `account` from what `store` kept, picks up where it left off, and syncs, unless another
    /// connection replaces `attempt` meanwhile.
    private func begin(_ store: SyncBaseStore, account: String, attempt: Int) async {
        await transport.start(with: store.state.transportState, account: account)
        guard attempt == connection else {
            return
        }
        await shared?.start(account: account)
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
        shared?.close()
        store = nil
        transport.stop()
        isTransportStarted = false
        heldZoneDeletions = []
        deliveredZones = []
        heldAway = []
        refetchRaised = false
        refetchAskedAnew = false
        wholeFetchFellShort = false
        refetchHeldOffline = false
        refetchesCutShort = 0
        engineFetchedWhileSyncing = false
        removeAllStaged()
        lastFetchStarted = .distantPast
        lastFetchReached = .distantPast
        lastCutOff = .distantPast
        welcomeResyncAskedFor = nil
        held = HeldRecords()
        sharedMedia = [:]
        shareParents = [:]
        trashAnswers = [:]
        putBackNotes = []
        sharingCopies = [:]
        needsReconnect = false
        failedSends = []
        failingZones = [:]
        issues = []
        keptIssues = [:]
        movedIssues = [:]
        uncompared = []
        awaitingConfirmation = []
        stopSharingQuestions = []
        detachedWorkspaces = []
        sharedNotes = [:]
        sharedNoteEdits = [:]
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
                // Their records went unapplied, so what they hold that never synced waits for the refetch to show them.
                state.rejoining.formUnion(state.deferred)
                state.deferred = []
                state.settingsDeferred = false
                state.notesLockDeferred = false
                state.deferredAt = nil
            }
            requestRefetch()
        }
        transport.enqueue(store.state.outgoingTombstones.sorted { $0.rawValue < $1.rawValue }.map { .save(.tombstone($0)) })
        transport.enqueue(store.state.outgoingZoneDeletions.sorted { $0.rawValue < $1.rawValue }.map { .deleteZone(.workspace($0)) })
        // Withdrawals go again once comparing each folder shows it's up (`offerWithdrawals`).
        uncompared = store.state.outgoingWithdrawals
        // Items held for a whole fetch that nothing asks for any more, as after a quit mid-removal or a crash, ask again.
        let stillHeld = store.state.rejoining.contains { registry.workspace($0) != nil && !store.state.deferred.contains($0) }
        let owesWorkspaces = syncsWorkspaces && (!store.state.wholeFetchApplied || !store.state.pinsFetched || stillHeld)
        if owesWorkspaces || !store.state.notesLockFetched, !store.state.needsRefetch {
            requestRefetch()
        }
        store.save()
        await reconcileEverything()
    }

    /// Writes what sync keeps on this device, before the app may end: as it quits or goes to the background. Changes
    /// held for unsaved edits are fetched again next time, since they're kept only in memory, and until then their
    /// workspaces send nothing that never synced, which may be the same items (`isClaimedByHeld`).
    public func flush() {
        shared?.flush()
        if !held.isEmpty {
            store?.update { state in
                state.needsRefetch = true
                state.rejoining.formUnion(held.records.keys.compactMap(\.zone.workspace))
            }
        }
        store?.save()
    }

    /// Mirrors the choices `store` keeps, for Settings.
    func publishChoices() {
        awaitingConfirmation = store?.state.awaitingConfirmation ?? []
        detachedWorkspaces = store?.state.detached ?? []
        publishSharing()
    }
}
