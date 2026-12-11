import Foundation
import MarkneatKit
import SystemConfiguration

/// Everything the app's windows share, made once at launch. Tests build their own over a temporary profile, a fake
/// `AppSystem`, and a manual clock.
@MainActor
final class AppServices {
    static let shared: AppServices = {
        #if DEBUG
        if let demo = DemoMode.current {
            return demo.makeServices()
        }
        // Opened any other way, the demo copy would run as an ordinary app over storage of its own nothing cleans up.
        if Bundle.main.bundleIdentifier == DemoMode.bundleIdentifier {
            fatalError("Markneat Demo runs only through scripts/run.sh --demo and scripts/screenshots.sh, which name a scene.")
        }
        if let device = SyncDevice.current {
            return device.makeServices()
        }
        return AppServices(profile: .production, system: LiveSystem(), sharesNotes: true)
        #else
        return AppServices(profile: .production, system: LiveSystem())
        #endif
    }()

    let profile: AppStorageProfile
    let system: any AppSystem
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
    let menuTracking = MenuTracking()
    let installedFonts: InstalledFonts
    /// Whether windows offer sharing notes with people, which only a dev build does while sharing is built.
    let sharesNotes: Bool
    private(set) lazy var router = WorkspaceRouter(services: self)
    private(set) lazy var lifecycle = AppLifecycle(services: self)
    private let updateManager: AppUpdateManager
    private let updateHelper: PendingUpdateHelper
    private(set) lazy var updates = UpdatesModel(manager: updateManager, helper: updateHelper, services: self)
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
            // The computer name Sharing shows, read locally: `Host.current()` can wait on DNS.
            macName: (SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Another Mac") + macNameSuffix,
            sharesNotes: sharesNotes
        )
        return ICloudSyncModel(
            sync: sync,
            shareService: sync == nil ? nil : CloudKitShareService(),
            settings: settings,
            registry: workspaces,
            system: system,
            profileExpiry: profile.isEphemeral ? nil : ProvisioningProfile.expirationDate(of: ProvisioningProfile.embeddedURL)
        )
    }()
    private lazy var syncHost = AppSyncHost(services: self)
    /// Holds sessions whose window closed before their edits could be saved, until they save or are discarded.
    let appOwner = SessionOwner()
    /// Asks what to do with such a session; `AppDelegate` sets it.
    var onOrphanedEdits: (@MainActor (DocumentSession) -> Void)?
    /// What follows this Mac's name in conflict copies other Macs make of its versions: a second copy of the dev build
    /// numbers itself (`SyncDevice`).
    private let macNameSuffix: String

    init(
        profile: AppStorageProfile,
        system: any AppSystem,
        clock: any Clock<Duration> = ContinuousClock(),
        tagClock: any Clock<Duration> = ContinuousClock(),
        storage: any DocumentStorage = FileSystemDocumentStorage(),
        monitorFactory: @escaping WorkspaceChangeMonitorFactory = FSEventsWorkspaceMonitor.factory,
        updates: AppUpdateManager? = nil,
        updateHelper: PendingUpdateHelper = PendingUpdateHelper(),
        fontChanges: NotificationCenter = .default,
        summarizer: any DocumentSummarizer = SystemModelSummarizer(),
        macNameSuffix: String = "",
        sharesNotes: Bool = false
    ) {
        self.profile = profile
        self.sharesNotes = sharesNotes
        self.macNameSuffix = macNameSuffix
        installedFonts = InstalledFonts(center: fontChanges)
        self.system = system
        self.clock = clock
        self.tagClock = tagClock
        self.monitorFactory = monitorFactory
        workspaces = InternalWorkspaceRegistry(profile: profile)
        workspaceState = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        restoreSet = RestoreSetStore(fileURL: profile.restoreSetURL)
        recents = RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL)
        settings = SettingsStore(preferences: profile.preferences)
        sessions = DocumentSessionRegistry(storage: storage, clock: clock)
        files = FileOperations(trash: profile.trash)
        summaries = DocumentSummaries(clock: clock, summarizer: summarizer, storeURL: profile.summariesURL)
        self.updateHelper = updateHelper
        updateManager = updates ?? .make(for: profile, helper: updateHelper)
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

    /// Forgets what this Mac keeps about a workspace that's gone: its window's state, and its tags, which the window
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
