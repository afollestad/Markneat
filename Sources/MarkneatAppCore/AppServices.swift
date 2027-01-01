import Foundation
import MarkneatKit
import MarkneatWidgetData
import WidgetKit

/// Everything the app's windows share, made once at launch with what differs by platform handed in by each app.
@MainActor
package final class AppServices {
    package let profile: AppStorageProfile
    package let system: any AppSystem
    package let clock: any Clock<Duration>
    /// How long a note is in sight before the next launch may open it again (`WorkspaceViewState.isOpening`).
    package var noteShowingDelay = Duration.seconds(5)
    /// The tag indexes' batching and writes (`WorkspaceTagIndex`), apart from `clock`: they sleep while a scan runs,
    /// which a test stepping a window's debounces on `clock` would count.
    package let tagClock: any Clock<Duration>
    private let monitorFactory: WorkspaceChangeMonitorFactory
    package let workspaces: InternalWorkspaceRegistry
    package let workspaceState: WorkspaceStateStore
    package let restoreSet: RestoreSetStore
    package let recents: RecentWorkspacesStore
    package let settings: SettingsStore
    package let notesLock: NotesLockStore
    /// The locked notes' keys unlocked now, which everything that reads a note's files shares.
    package let noteKeys = NoteKeyring()
    package private(set) lazy var notes = NotesLockService(
        services: self, keys: noteKeys, keychain: profile.keychainService.map(DeviceNoteKeychain.init) ?? MemoryNoteKeychain()
    )
    package let sessions: DocumentSessionRegistry
    package let files: FileOperations
    package let summaries: DocumentSummaries
    package let sketchDrafts: SketchDrafts
    package let windows = WindowDirectory()
    package let installedFonts: InstalledFonts
    /// The other platform's app, which Settings ▸ General offers; `nil` where Settings doesn't offer one.
    package let companionApp: CompanionApp?
    /// Whether this platform's editors check grammar as well as spelling, as Settings ▸ Editing says.
    let checksGrammar: Bool
    #if DEBUG
    /// What a demo launch's windows do for its captures, `nil` for an ordinary launch.
    package var demo: DemoWindows?
    #endif
    package private(set) lazy var router = WorkspaceRouter(services: self)
    package private(set) lazy var lifecycle = AppLifecycle(services: self)
    /// The Settings window's model, one for the app, so the toolbar gear and the menu can pick its page.
    package private(set) lazy var settingsWindow = SettingsModel(services: self)
    /// Swapped in tests for one that reloads no widget.
    package lazy var widgets: WidgetPublisher? = profile.widgetSnapshotURL.map { url in
        WidgetPublisher(services: self, file: WidgetSnapshotFile(url: url), clock: ContinuousClock()) {
            WidgetCenter.shared.reloadAllTimelines()
            // A watch face lists a complication per workspace (`NotesProvider.recommendations()`).
            WidgetCenter.shared.invalidateConfigurationRecommendations()
        }
    }
    /// iCloud sync, for Settings ▸ iCloud and the sidebar; it never runs over a test or demo profile, so a test swaps in
    /// one over a stubbed sync.
    package lazy var iCloud: ICloudSyncModel = {
        let sync = WorkspaceSync.iCloud(
            profile: profile,
            stores: SyncedStores(workspaces: workspaces, settings: settings, notesLock: notesLock),
            host: syncHost,
            machine: machine,
            rewrites: sessions.rewrites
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
    package let appOwner = SessionOwner()
    /// Asks what to do with such a session, given its window's folder access; each app sets it.
    package var onOrphanedEdits: (@MainActor (DocumentSession, FolderAccess?) -> Void)?
    /// The device sync runs on.
    private let machine: SyncMachine
    /// When the app's provisioning profile, and with it iCloud, expires.
    private let profileExpiry: () -> Date?

    package init(
        profile: AppStorageProfile,
        system: any AppSystem,
        machine: SyncMachine,
        profileExpiry: @escaping () -> Date?,
        installedFonts: InstalledFonts,
        companionApp: CompanionApp?,
        checksGrammar: Bool,
        clock: any Clock<Duration> = ContinuousClock(),
        tagClock: any Clock<Duration> = ContinuousClock(),
        storage: (any DocumentStorage)? = nil,
        conflictVersions: any ConflictVersionSource = SystemConflictVersions(),
        trash: (any FileTrashing)? = nil,
        summarizer: any DocumentSummarizer
    ) {
        self.profile = profile
        self.machine = machine
        self.profileExpiry = profileExpiry
        self.installedFonts = installedFonts
        self.companionApp = companionApp
        self.checksGrammar = checksGrammar
        self.system = system
        self.clock = clock
        self.tagClock = tagClock
        monitorFactory = machine.monitorFactory ?? { _, _ in nil }
        workspaces = InternalWorkspaceRegistry(profile: profile)
        workspaceState = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        restoreSet = RestoreSetStore(fileURL: profile.restoreSetURL)
        recents = RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL)
        settings = SettingsStore(preferences: profile.preferences)
        notesLock = NotesLockStore(fileURL: profile.notesLockURL)
        sessions = DocumentSessionRegistry(
            storage: storage ?? FileSystemDocumentStorage(keys: noteKeys),
            versions: conflictVersions,
            clock: clock,
            keys: noteKeys,
            trashDirectory: profile.trashDirectory
        )
        files = FileOperations(trash: trash ?? profile.trash, keys: noteKeys)
        summaries = DocumentSummaries(clock: clock, summarizer: summarizer, storeURL: profile.summariesURL)
        sketchDrafts = SketchDrafts(profile)
        summaries.onNoteChange = { [sketchDrafts] change in
            switch change {
            case .locked(let note):
                sketchDrafts.removeAll(of: note)
            case .moved(let from, let destination):
                sketchDrafts.itemMoved(from: from, to: destination)
            }
        }
        workspaceState.onPinsChanged = { [weak self] workspace, paths in
            self?.iCloud.pinsChanged(paths, in: workspace)
        }
    }

    /// The folder a workspace shows: an iCloud workspace's own folder, where a folder workspace is now, or the one a file
    /// opened alone is in.
    package func root(of workspace: WorkspaceRef) -> URL? {
        open(workspace)?.url
    }

    /// `root(of:)`, with a folder's or file's access, which an iOS build must hold to reach it (`FolderAccess`).
    package func open(_ workspace: WorkspaceRef, mounting: Bool = true) -> (url: URL, access: FolderAccess?)? {
        switch workspace {
        case .internal(let id):
            workspaces.directory(for: id).map { ($0, nil) }
        case .folder(let location):
            location.open(mounting: mounting).map { ($0.location.url, $0.access) }
        case .file(let location):
            openAlone(location, mounting: mounting).map { ($0.location.url.deletingLastPathComponent(), $0.access) }
        }
    }

    /// Where a file opened alone is now, with its access: not in Recently Deleted, where another window may have put it.
    package func openAlone(_ location: FolderLocation, mounting: Bool = true) -> (location: FolderLocation, access: FolderAccess)? {
        location.open(mounting: mounting, trash: profile.trashDirectory)
    }

    /// Watches `root`, suspended while the app is in the background until it comes back (`AppLifecycle`), as when sync
    /// renames a workspace there: watchOS ends an app suspended while it presents a file.
    package func monitor(_ root: URL, onChange: @escaping @MainActor ([WorkspaceFileEvent]) -> Void) -> (any WorkspaceChangeMonitor)? {
        let monitor = monitorFactory(root, onChange)
        if lifecycle.isInBackground {
            monitor?.suspend()
        }
        return monitor
    }

    /// Forgets what this device keeps about a workspace that's gone: its window's state, and its tags, which its
    /// windows stop writing at once.
    package func forget(_ workspace: WorkspaceRef) {
        workspaceState.forget(workspace)
        windows.models(for: workspace).forEach { $0.dropTags() }
        try? FileManager.default.removeItem(at: profile.tagIndexURL(for: workspace))
    }

    /// The name a workspace goes by in titles and menus.
    package func name(of workspace: WorkspaceRef) -> String {
        switch workspace {
        case .internal(let id):
            workspaces.workspace(id)?.name ?? "iCloud Workspace"
        case .folder(let location), .file(let location):
            location.url.lastPathComponent
        }
    }
}

/// The other platform's Markneat, as Settings ▸ General offers it.
package struct CompanionApp {
    /// The row's heading, as in “Markneat for iPhone and iPad”.
    package let name: String
    package let pitch: String
    package let actionTitle: String
    package let url: URL
    /// Settings ▸ General's description while the row shows.
    let pageDescription: String

    package init(name: String, pitch: String, actionTitle: String, url: URL, pageDescription: String) {
        self.name = name
        self.pitch = pitch
        self.actionTitle = actionTitle
        self.url = url
        self.pageDescription = pageDescription
    }
}

#if DEBUG
/// What a demo launch's windows do beyond an ordinary one's.
package struct DemoWindows {
    /// The open image shows its resize handle.
    package let showsImageHandle: Bool
    /// Each file opened takes the keyboard, as a capture's toolbar draws its formatting enabled only while the editor
    /// has it.
    package let focusesEditor: Bool

    package init(showsImageHandle: Bool, focusesEditor: Bool) {
        self.showsImageHandle = showsImageHandle
        self.focusesEditor = focusesEditor
    }
}
#endif
