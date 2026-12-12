import Foundation
import MarkneatKit

/// Everything the app's windows share, made once at launch with what differs by platform handed in by each app.
@MainActor
final class AppServices {
    let profile: AppStorageProfile
    let system: any AppSystem
    let printer: any DocumentPrinter
    let clock: any Clock<Duration>
    /// The tag indexes' batching and writes (`WorkspaceTagIndex`), apart from `clock`: they sleep while a scan runs,
    /// which a test stepping a window's debounces on `clock` would count.
    let tagClock: any Clock<Duration>
    let monitorFactory: WorkspaceChangeMonitorFactory
    let workspaces: InternalWorkspaceRegistry
    let workspaceState: WorkspaceStateStore
    let restoreSet: RestoreSetStore
    let recents: RecentWorkspacesStore
    let settings: SettingsStore
    let sessions: DocumentSessionRegistry
    let files: FileOperations
    let summaries: DocumentSummaries
    let windows = WindowDirectory()
    let installedFonts: InstalledFonts
    private(set) lazy var router = WorkspaceRouter(services: self)
    private(set) lazy var lifecycle = AppLifecycle(services: self)
    /// The Settings window's model, one for the app, so the toolbar gear and the menu can pick its page.
    private(set) lazy var settingsWindow = SettingsModel(services: self)
    /// iCloud sync, for Settings ▸ iCloud and the sidebar; it never runs over a test or demo profile, so a test swaps in
    /// one over a stubbed sync.
    lazy var iCloud: ICloudSyncModel = {
        let sync = WorkspaceSync.iCloud(
            profile: profile,
            registry: workspaces,
            settings: settings,
            host: syncHost,
            machine: machine
        )
        return ICloudSyncModel(
            sync: sync,
            shareService: sync == nil ? nil : CloudKitShareService(),
            settings: settings,
            registry: workspaces,
            system: system,
            profileExpiry: profile.isEphemeral ? nil : profileExpiry(),
            clock: clock
        )
    }()
    private lazy var syncHost = AppSyncHost(services: self)
    /// Holds sessions whose window closed before their edits could be saved, until they save or are discarded.
    let appOwner = SessionOwner()
    /// Asks what to do with such a session; `AppDelegate` sets it.
    var onOrphanedEdits: (@MainActor (DocumentSession) -> Void)?
    /// The device sync runs on.
    private let machine: SyncMachine
    /// When the app's provisioning profile, and with it iCloud, expires.
    private let profileExpiry: () -> Date?

    init(
        profile: AppStorageProfile,
        system: any AppSystem,
        machine: SyncMachine,
        profileExpiry: @escaping () -> Date?,
        printer: any DocumentPrinter,
        installedFonts: InstalledFonts,
        clock: any Clock<Duration> = ContinuousClock(),
        tagClock: any Clock<Duration> = ContinuousClock(),
        storage: any DocumentStorage = FileSystemDocumentStorage(),
        summarizer: any DocumentSummarizer = SystemModelSummarizer()
    ) {
        self.profile = profile
        self.machine = machine
        self.profileExpiry = profileExpiry
        self.installedFonts = installedFonts
        self.system = system
        self.printer = printer
        self.clock = clock
        self.tagClock = tagClock
        monitorFactory = machine.monitorFactory ?? { _, _ in nil }
        workspaces = InternalWorkspaceRegistry(profile: profile)
        workspaceState = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        restoreSet = RestoreSetStore(fileURL: profile.restoreSetURL)
        recents = RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL)
        settings = SettingsStore(preferences: profile.preferences)
        sessions = DocumentSessionRegistry(storage: storage, clock: clock)
        files = FileOperations(trash: profile.trash)
        summaries = DocumentSummaries(clock: clock, summarizer: summarizer, storeURL: profile.summariesURL)
    }

    /// The folder a workspace shows: an iCloud workspace's own folder, or where a folder workspace is now.
    func root(of workspace: WorkspaceRef) -> URL? {
        switch workspace {
        case .internal(let id):
            workspaces.directory(for: id)
        case .folder(let location):
            location.resolved()?.url
        }
    }

    /// Forgets what this device keeps about a workspace that's gone: its window's state, and its tags, which the window
    /// showing it stops writing at once.
    func forget(_ workspace: WorkspaceRef) {
        workspaceState.forget(workspace)
        windows.model(for: workspace)?.dropTags()
        try? FileManager.default.removeItem(at: profile.tagIndexURL(for: workspace))
    }

    /// The name a workspace goes by in titles and menus.
    func name(of workspace: WorkspaceRef) -> String {
        switch workspace {
        case .internal(let id):
            workspaces.workspace(id)?.name ?? "iCloud Workspace"
        case .folder(let location):
            location.url.lastPathComponent
        }
    }
}
