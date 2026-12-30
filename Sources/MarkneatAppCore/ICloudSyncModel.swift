import Foundation
import MarkneatKit
import Observation

/// iCloud sync for Settings ▸ iCloud and the sidebar: started at launch when either of its toggles is on, told when
/// Markneat comes forward, and handed the choices only the person can make.
@MainActor
@Observable
package final class ICloudSyncModel {
    /// How far ahead Settings warns that this build's provisioning profile expires.
    static let expiryWarningInterval: TimeInterval = 30 * 24 * 60 * 60

    /// `nil` where sync can't run: a test or demo profile, which must never reach iCloud, or a build without the
    /// entitlement.
    @ObservationIgnored package let sync: WorkspaceSync?
    /// Where sync runs, the shares the share sheet makes and finds.
    @ObservationIgnored package let shareService: CloudKitShareService?
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored package let registry: InternalWorkspaceRegistry
    @ObservationIgnored package let system: any AppSystem
    /// When this build's provisioning profile expires; `nil` when it has none, as a debug build signed ad hoc.
    @ObservationIgnored private let profileExpiry: Date?
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored package let clock: any Clock<Duration>
    /// Sync starting at launch, until its first connection and sync end.
    @ObservationIgnored package private(set) var starting: Task<Void, Never>?
    /// Old backups going at launch, which any start of sync waits for (`WorkspaceSync.purgeExpiredBackups()`).
    @ObservationIgnored private(set) var purging: Task<Void, Never>?
    /// Whether the sidebar shows sync at work (`busyChanged`).
    package internal(set) var showsActivity = false
    @ObservationIgnored var isBusy = false
    @ObservationIgnored var activityTask: Task<Void, Never>?

    init(
        sync: WorkspaceSync?,
        shareService: CloudKitShareService? = nil,
        settings: SettingsStore,
        registry: InternalWorkspaceRegistry,
        system: any AppSystem,
        profileExpiry: Date?,
        now: @escaping () -> Date = Date.init,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.sync = sync
        self.shareService = shareService
        self.settings = settings
        self.registry = registry
        self.system = system
        self.profileExpiry = profileExpiry
        self.now = now
        self.clock = clock
        sync?.activity.onChange = { [weak self] busy in
            self?.busyChanged(busy)
        }
        // Sync already stopped itself; the toggles only follow, so Settings keeps saying why.
        sync?.onStop = { [weak self] _ in
            self?.settings.update { settings in
                settings.syncsWorkspaces = false
                settings.syncsSettings = false
            }
        }
    }

    package var isAvailable: Bool {
        sync != nil
    }

    package var status: SyncStatus {
        sync?.status ?? .unavailable
    }

    package var issues: [String] {
        sync?.issues ?? []
    }

    package var syncsWorkspaces: Bool {
        settings.settings.syncsWorkspaces
    }

    package var syncsSettings: Bool {
        settings.settings.syncsSettings
    }

    /// Whether sync runs at all: it does while either toggle is on.
    package var isOn: Bool {
        syncsWorkspaces || syncsSettings
    }

    // MARK: - Lifecycle

    /// Deletes old backups at launch, then starts sync if Settings has it on.
    package func start() {
        guard let sync else {
            return
        }
        Task {
            await askStopSharingQuestions()
        }
        let purging = Task { await sync.purgeExpiredBackups() }
        self.purging = purging
        guard isOn else {
            return
        }
        starting = Task {
            await purging.value
            // Turned off again before this ran, it stays off.
            if isOn {
                await sync.start()
            }
        }
    }

    /// Stops sync where settings that couldn't be read at launch have it off: until they're read, it's on.
    func settingsRead() {
        if !isOn, sync?.isStarted == true {
            sync?.stop()
        }
    }

    package func setSyncsWorkspaces(_ isOn: Bool) {
        settings.update { $0.syncsWorkspaces = isOn }
        togglesChanged()
    }

    package func setSyncsSettings(_ isOn: Bool) {
        settings.update { $0.syncsSettings = isOn }
        togglesChanged()
    }

    private func togglesChanged() {
        guard let sync else {
            return
        }
        guard isOn else {
            sync.stop()
            return
        }
        Task {
            await follow(sync)
        }
    }

    /// Starts sync, or has it take up what a toggle changed.
    private func follow(_ sync: WorkspaceSync) async {
        await purging?.value
        // Both toggles can change before this runs.
        guard isOn else {
            return
        }
        // What a toggle left out while off was skipped by any fetch since, so everything is fetched again.
        if sync.isStarted {
            await sync.optionsChanged()
        } else {
            await sync.start(refetching: true)
        }
    }

    /// Turns on syncing workspaces, returning once sync has started with them or taken them up.
    package func turnOnWorkspaceSync() async {
        guard let sync, !syncsWorkspaces else {
            return
        }
        settings.update { $0.syncsWorkspaces = true }
        await follow(sync)
    }

    /// Coming forward syncs, since macOS delivers CloudKit's pushes lazily to an app in the background.
    package func setActive(_ isActive: Bool) {
        guard let sync else {
            return
        }
        Task {
            await sync.setActive(isActive)
        }
    }

    /// iOS's backgrounding (`WorkspaceSync.enterBackground()`), returning once what changed here has gone.
    package func enterBackground() async {
        await sync?.enterBackground()
    }

    package func stopFollowingFiles() {
        sync?.stopFollowingFiles()
    }

    package func enterForeground() {
        guard let sync else {
            return
        }
        Task {
            await sync.enterForeground()
        }
    }

    /// Sync Now: fetches and sends, trying again whatever failed before.
    package func syncNow() {
        guard let sync else {
            return
        }
        Task {
            await sync.syncNow(retryingFailures: true)
        }
    }

    /// A sync begun now, after the launch's if sync is still starting, returning once it ends.
    package func syncAndWait() async {
        guard let sync, isOn else {
            return
        }
        await starting?.value
        await sync.syncAndWait()
    }

    /// Writes what sync keeps, before the app may end: as the Mac app quits, or as iOS's background time runs out.
    package func flush() {
        sync?.flush()
    }

    // MARK: - Choices

    package func resolveAccountChange(_ choice: AccountChoice) {
        Task {
            await sync?.resolveAccountChange(choice)
        }
    }

    /// The workspaces another Mac deleted, which wait for `confirmDeletion`, with their names.
    package var deletionsAwaitingConfirmation: [InternalWorkspace] {
        (sync?.awaitingConfirmation ?? []).compactMap { registry.workspace($0) }
    }

    package func confirmDeletion(of id: WorkspaceID, _ confirmed: Bool) {
        Task {
            await sync?.confirmDeletion(of: id, confirmed)
        }
    }

    /// The workspaces that stay on this Mac and no longer sync, which `syncAgain` brings back, sorted by name.
    package var detachedWorkspaces: [InternalWorkspace] {
        (sync?.detachedWorkspaces ?? []).compactMap { registry.workspace($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Sync Again: syncs a workspace kept on this Mac to the other Macs again, merging with what they hold of it.
    package func syncAgain(_ id: WorkspaceID) {
        Task {
            await sync?.syncAgain(id)
        }
    }

    /// Whether something waits for the person: a choice, or a failure.
    package var needsAttention: Bool {
        !deletionsAwaitingConfirmation.isEmpty || Self.needsAttention(status)
    }

    static func needsAttention(_ status: SyncStatus) -> Bool {
        switch status {
        case .accountChanged, .stopped, .failed:
            return true
        case .unavailable, .off, .signedOut, .syncing, .upToDate:
            return false
        }
    }

    // MARK: - Settings links

    package var backupDirectory: URL? {
        sync?.backupDirectory
    }

    package func showBackup() {
        if let backupDirectory {
            system.reveal([backupDirectory])
        }
    }

    package func openICloudSettings() {
        system.openICloudSettings()
    }

    /// When this build stops opening, once that's within `expiryWarningInterval`.
    package var profileExpiryWarning: Date? {
        profileExpiry.flatMap { $0.timeIntervalSince(now()) < Self.expiryWarningInterval ? $0 : nil }
    }
}
