import Foundation

/// The iCloud account sync runs as: which one this Mac last synced with, the copy taken before an account first syncs
/// here, and what a new account or a reset of the account's data does.
extension WorkspaceSync {
    /// Syncs through the signed-in iCloud account, or `nil` in a build that can't use iCloud (`SyncMachine.isEntitled`),
    /// such as an ad hoc one, where `CKContainer` would trap, or in an ephemeral profile, which must never reach iCloud.
    public static func iCloud(
        profile: AppStorageProfile,
        stores: SyncedStores,
        host: any WorkspaceSyncHost,
        machine: SyncMachine,
        rewrites: RewriteExpectations
    ) -> WorkspaceSync? {
        guard !profile.isEphemeral, machine.isEntitled else {
            return nil
        }
        let staging = profile.syncDirectory.appendingPathComponent("Staging", isDirectory: true)
        let sync = WorkspaceSync(
            registry: stores.workspaces,
            settings: stores.settings,
            notesLock: stores.notesLock,
            host: host,
            transport: CloudKitSyncTransport(stagingDirectory: staging),
            directory: profile.syncDirectory,
            trash: profile.trash,
            deviceName: machine.deviceName(),
            personName: machine.personName,
            monitorFactory: machine.monitorFactory,
            sharedTransport: CloudKitSyncTransport(stagingDirectory: staging.appendingPathComponent("Shared", isDirectory: true), scope: .shared),
            rewrites: rewrites
        )
        sync.marksDownload = machine.marksDownload
        return sync
    }

    /// Whether everything sync compares with the account reads: before that, what's missing here would go out as deleted
    /// or reset. Tried again with the next sync.
    func readsWhatsKept() -> Bool {
        registry.readAgain()
        // Started on settings not read yet, which say on.
        if settings.readAgain(), !settings.settings.syncsWorkspaces, !settings.settings.syncsSettings {
            stop()
            return false
        }
        notesLock?.readAgain()
        let readsPins = host.map { $0.pinnedPaths(in: registry.lastUsedID) != nil } ?? true
        guard !registry.isUnread, notesLock?.isUnread != true, readsPins, !SyncBaseStore.isUnread(in: directory) else {
            SyncLog.logger.error("Couldn't read what's kept on this device; syncing later")
            needsReconnect = true
            status = .failed("Markneat couldn't read its files on this device. It tries again with the next sync.")
            return false
        }
        return true
    }

    func accountReadFailed(_ error: any Error) {
        if case SyncTransportError.unentitled = error {
            SyncLog.logger.error("This build can't use the iCloud container")
            status = .unavailable
        } else {
            SyncLog.logger.error("Couldn't read the iCloud account")
            needsReconnect = true
            status = .failed("Markneat couldn't reach iCloud. It tries again with the next sync.")
        }
    }

    /// Takes up the account's store, just opened.
    func opened() {
        tellHostOfMoves()
        takeAppPins()
        // Once the store says which workspaces sync.
        shared?.publishReceivedNotes()
        lastReceivedPaths = [:]
        status = .syncing
        removeStaging()
    }

    /// Backs up what's here before an account's first sync, and sets it aside when starting fresh; `false` when another
    /// connection replaced `attempt` meanwhile.
    func prepare(_ store: SyncBaseStore, choosing choice: AccountChoice?, attempt: Int) async -> Bool {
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

    /// After another account signed in: merges this Mac's workspaces into it, or sets them aside for its own.
    public func resolveAccountChange(_ choice: AccountChoice) async {
        guard status == .accountChanged else {
            return
        }
        await connect(choosing: choice)
    }

    /// The copy the last account to sync here took before its first sync, for Show Backup in Finder; `nil` when there's
    /// none.
    public var backupDirectory: URL? {
        guard let folder = lastAccountFolder() else {
            return nil
        }
        let backup = directory.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(SyncBaseStore.backupFolderName, isDirectory: true)
        return FileManager.default.fileExists(atPath: backup.path) ? backup : nil
    }

    /// Deletes every account's backup once it's older than `RecentlyDeletedTrash.keptFor`; one whose age can't be read stays.
    /// Never while a connection may run: it could take one just made for the old one.
    public func purgeExpiredBackups() async {
        await Self.removeBackups(in: directory, madeBefore: now().addingTimeInterval(-RecentlyDeletedTrash.keptFor))
    }

    @concurrent
    private static func removeBackups(in directory: URL, madeBefore cutoff: Date) async {
        let accounts = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for account in accounts {
            let backup = account.appendingPathComponent(SyncBaseStore.backupFolderName, isDirectory: true)
            if let made = try? backup.resourceValues(forKeys: [.creationDateKey]).creationDate, made < cutoff {
                try? FileManager.default.removeItem(at: backup)
            }
        }
    }

    private var accountMarker: URL {
        directory.appendingPathComponent("account")
    }

    func lastAccountFolder() -> String? {
        (try? String(contentsOf: accountMarker, encoding: .utf8)).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func rememberAccountFolder(_ folder: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? Data(folder.utf8).write(to: accountMarker, options: .atomic)
    }

    /// Copies every workspace's folder and the list of them into `folder`, replacing an older copy, before an account's
    /// first sync here merges anything into them: a safety net should a merge go wrong. Best effort, off the main actor,
    /// since sync shouldn't wait on a copy that can't be made; on APFS each file is a clone, so it's quick.
    func backUp(into folder: URL) async {
        let sources = [registry.directory, registry.directory.deletingLastPathComponent().appendingPathComponent("workspaces.json")]
        await Self.copy(sources, into: folder)
    }

    @concurrent
    private static func copy(_ sources: [URL], into folder: URL) async {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            return
        }
        for source in sources where files.fileExists(atPath: source.path) {
            try? files.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        }
    }

    /// Starting fresh with a new account: every workspace here goes to the Trash, after the backup its first sync took,
    /// except Notes, whose files do, so there's always one to open. The new account's then come down as they are.
    func setAsideForNewAccount() async {
        try? notesLock?.setAside()
        // So no window the removals below reopen is onto one about to go.
        registry.markUsed(.notes)
        for workspace in registry.workspaces where workspace.id != .notes {
            await remove(workspace.id)
        }
        if let notes = registry.directory(for: .notes) {
            // An open document can't go yet: Notes stays as it is, and merges.
            guard await host?.releaseWorkspace(.notes) ?? true else {
                return
            }
            let files = FileManager.default
            let children = (try? files.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            for child in children {
                _ = try? trash.trash(child)
            }
        } else {
            _ = try? registry.adoptSynced(.notes, name: InternalWorkspaceRegistry.defaultName)
        }
    }

    /// Moves a workspace to the Trash for sync, once the windows showing it let go and `condition` still holds; `false`
    /// when one couldn't, the condition no longer holds, or it's the last workspace, which stays.
    @discardableResult
    func remove(_ id: WorkspaceID, ifStill condition: (() -> Bool)? = nil) async -> Bool {
        removing.insert(id)
        defer { removing.remove(id) }
        guard await host?.releaseWorkspace(id) ?? true, condition?() ?? true else {
            return false
        }
        do {
            try registry.removeSynced(id)
        } catch {
            return false
        }
        host?.workspaceRemoved(id)
        dropIssues(of: id)
        return true
    }

    /// Turns sync off after the account's data for Markneat was deleted or reset: the SDK requires dropping what was
    /// cached and never sending it back on its own. The workspaces are the person's files, so they stay.
    func stopAfterServerReset(_ reason: SyncStopReason) {
        let kind = switch reason {
        case .dataDeleted: "deleted"
        case .encryptionReset: "reset"
        }
        SyncLog.logger.notice("Stopped: iCloud's data for Markneat was \(kind, privacy: .public)")
        // The transport isn't reset here, which would hand what's queued to a new engine for it to send; stopping ends
        // the engine, queue and all, and turning sync on again starts from no state.
        store?.reset()
        store = nil
        halt()
        status = .stopped(reason)
        onStop?(reason)
    }

    // MARK: - Staging

    /// Where assets wait: copies of files being sent, and files fetched, before they move into place.
    var stagingDirectory: URL {
        directory.appendingPathComponent("Staging", isDirectory: true)
    }

    var outgoingReader: SyncFileReader {
        SyncFileReader(staging: stagingDirectory.appendingPathComponent("Outgoing", isDirectory: true))
    }

    /// Removes the staged copy `id` went out with.
    func removeStaged(for id: SyncRecordID) {
        if let staged = sent[id]?.staged {
            try? FileManager.default.removeItem(at: staged)
        }
        sent[id]?.staged = nil
    }

    func removeAllStaged() {
        for record in sent.values {
            if let staged = record.staged {
                try? FileManager.default.removeItem(at: staged)
            }
        }
        sent = [:]
    }

    /// Clears what a previous connection left staged, sent or fetched.
    func removeStaging() {
        try? FileManager.default.removeItem(at: stagingDirectory)
    }
}

/// What sync carries between the account's devices, as this one keeps it.
public struct SyncedStores {
    let workspaces: InternalWorkspaceRegistry
    let settings: SettingsStore
    let notesLock: NotesLockStore

    public init(workspaces: InternalWorkspaceRegistry, settings: SettingsStore, notesLock: NotesLockStore) {
        self.workspaces = workspaces
        self.settings = settings
        self.notesLock = notesLock
    }
}
