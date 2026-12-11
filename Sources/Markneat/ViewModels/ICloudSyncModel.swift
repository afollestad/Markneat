import Foundation
import MarkneatKit
import Observation

/// iCloud sync for Settings ▸ iCloud and the sidebar: started at launch when either of its toggles is on, told when
/// Markneat comes forward, and handed the choices only the person can make.
@MainActor
@Observable
final class ICloudSyncModel {
    /// The Apple Account pane's iCloud section. A macOS that doesn't know the anchor still opens Apple Account, one click
    /// from iCloud.
    static let iCloudSettingsURL = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings?iCloud")
    /// How far ahead Settings warns that this build's provisioning profile expires.
    static let expiryWarningInterval: TimeInterval = 30 * 24 * 60 * 60

    /// `nil` where sync can't run: a test or demo profile, which must never reach iCloud, or a build without the
    /// entitlement.
    @ObservationIgnored let sync: WorkspaceSync?
    /// Where sync runs, the shares the share sheet makes and finds.
    @ObservationIgnored let shareService: CloudKitShareService?
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored let registry: InternalWorkspaceRegistry
    @ObservationIgnored let system: any AppSystem
    /// When this build's provisioning profile expires; `nil` when it has none, as a debug build signed ad hoc.
    @ObservationIgnored private let profileExpiry: Date?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored let clock: any Clock<Duration>
    /// Sync starting at launch, until its first connection and sync end.
    @ObservationIgnored private(set) var starting: Task<Void, Never>?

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
        // Sync already stopped itself; the toggles only follow, so Settings keeps saying why.
        sync?.onStop = { [weak self] _ in
            self?.settings.update { settings in
                settings.syncsWorkspaces = false
                settings.syncsSettings = false
            }
        }
    }

    var isAvailable: Bool {
        sync != nil
    }

    var status: SyncStatus {
        sync?.status ?? .unavailable
    }

    var issues: [String] {
        sync?.issues ?? []
    }

    var syncsWorkspaces: Bool {
        settings.settings.syncsWorkspaces
    }

    var syncsSettings: Bool {
        settings.settings.syncsSettings
    }

    /// Whether sync runs at all: it does while either toggle is on.
    var isOn: Bool {
        syncsWorkspaces || syncsSettings
    }

    // MARK: - Lifecycle

    /// Starts sync at launch, when Settings has it on.
    func start() {
        guard let sync else {
            return
        }
        Task {
            await askStopSharingQuestions()
        }
        guard isOn else {
            return
        }
        starting = Task {
            // Turned off again before this ran, it stays off.
            if isOn {
                await sync.start()
            }
        }
    }

    func setSyncsWorkspaces(_ isOn: Bool) {
        settings.update { $0.syncsWorkspaces = isOn }
        togglesChanged()
    }

    func setSyncsSettings(_ isOn: Bool) {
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
    func turnOnWorkspaceSync() async {
        guard let sync, !syncsWorkspaces else {
            return
        }
        settings.update { $0.syncsWorkspaces = true }
        await follow(sync)
    }

    /// Coming forward syncs, since macOS delivers CloudKit's pushes lazily to an app in the background.
    func setActive(_ isActive: Bool) {
        guard let sync else {
            return
        }
        Task {
            await sync.setActive(isActive)
        }
    }

    /// Sync Now: fetches and sends, trying again whatever failed before.
    func syncNow() {
        guard let sync else {
            return
        }
        Task {
            await sync.syncNow(retryingFailures: true)
        }
    }

    /// Writes what sync keeps on this Mac, as Markneat quits.
    func flush() {
        sync?.flush()
    }

    // MARK: - Choices

    func resolveAccountChange(_ choice: AccountChoice) {
        Task {
            await sync?.resolveAccountChange(choice)
        }
    }

    /// The workspaces another Mac deleted, which wait for `confirmDeletion`, with their names.
    var deletionsAwaitingConfirmation: [InternalWorkspace] {
        (sync?.awaitingConfirmation ?? []).compactMap { registry.workspace($0) }
    }

    func confirmDeletion(of id: WorkspaceID, _ confirmed: Bool) {
        Task {
            await sync?.confirmDeletion(of: id, confirmed)
        }
    }

    /// The workspaces that stay on this Mac and no longer sync, which `syncAgain` brings back, sorted by name.
    var detachedWorkspaces: [InternalWorkspace] {
        (sync?.detachedWorkspaces ?? []).compactMap { registry.workspace($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Sync Again: syncs a workspace kept on this Mac to the other Macs again, merging with what they hold of it.
    func syncAgain(_ id: WorkspaceID) {
        Task {
            await sync?.syncAgain(id)
        }
    }

    /// Whether something waits for the person: a choice, or a failure, which the sidebar marks.
    var needsAttention: Bool {
        if !deletionsAwaitingConfirmation.isEmpty {
            return true
        }
        switch status {
        case .accountChanged, .stopped, .failed:
            return true
        case .unavailable, .off, .signedOut, .syncing, .upToDate:
            return false
        }
    }

    // MARK: - Settings links

    var backupDirectory: URL? {
        sync?.backupDirectory
    }

    func showBackup() {
        if let backupDirectory {
            system.reveal([backupDirectory])
        }
    }

    func openICloudSettings() {
        if let url = Self.iCloudSettingsURL {
            system.openExternally(url)
        }
    }

    /// When this build stops opening, once that's within `expiryWarningInterval`.
    var profileExpiryWarning: Date? {
        profileExpiry.flatMap { $0.timeIntervalSince(now()) < Self.expiryWarningInterval ? $0 : nil }
    }
}
