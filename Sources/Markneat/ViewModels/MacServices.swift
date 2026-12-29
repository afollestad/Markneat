import AppKit
import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatKitMac
import MarkneatUI
import SystemConfiguration

/// What only the Mac app has, beside the `AppServices` both apps share.
@MainActor
final class MacServices {
    static let shared: MacServices = {
        let mac = launched()
        mac.services.openLockedImages(in: .shared)
        return mac
    }()

    private static func launched() -> MacServices {
        #if DEBUG
        if let demo = DemoMode.current {
            return demo.makeServices()
        }
        // Opened any other way, the demo copy would run as an ordinary app over storage of its own nothing cleans up.
        if Bundle.main.bundleIdentifier == DemoLaunch.bundleIdentifier {
            fatalError("Markneat Demo runs only through scripts/desktop/run.sh --demo and scripts/desktop/screenshots.sh, which name a scene.")
        }
        if let device = SyncDevice.current {
            return device.makeServices()
        }
        #endif
        return MacServices(profile: .production, system: LiveSystem())
    }

    let services: AppServices
    let editor: EditorServices
    let system: any MacSystem
    let menuTracking = MenuTracking()
    let printer: MacPrinter
    private let updateManager: AppUpdateManager
    private let updateHelper: PendingUpdateHelper
    private(set) lazy var updates = UpdatesModel(manager: updateManager, helper: updateHelper, mac: self)
    private(set) lazy var defaultApp = DefaultAppModel(system: system)

    /// `deviceNameSuffix` follows this Mac's name in conflict copies other Macs make of its versions: a second copy of
    /// the dev build numbers itself (`SyncDevice`).
    init(
        profile: AppStorageProfile,
        system: any MacSystem,
        clock: any Clock<Duration> = ContinuousClock(),
        tagClock: any Clock<Duration> = ContinuousClock(),
        storage: (any DocumentStorage)? = nil,
        conflictVersions: any ConflictVersionSource = SystemConflictVersions(),
        trash: (any FileTrashing)? = nil,
        monitorFactory: @escaping WorkspaceChangeMonitorFactory = FSEventsWorkspaceMonitor.factory,
        updates: AppUpdateManager? = nil,
        updateHelper: PendingUpdateHelper = PendingUpdateHelper(),
        fontChanges: NotificationCenter = .default,
        summarizer: any DocumentSummarizer = SystemModelSummarizer(),
        deviceNameSuffix: String = "",
        companionApp: CompanionApp? = MacServices.companionApp
    ) {
        self.system = system
        printer = MacPrinter(system: system)
        let machine = SyncMachine(
            isEntitled: SyncAvailability.isEntitled,
            // The computer name Sharing shows, read locally: `Host.current()` can wait on DNS.
            deviceName: { (SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Another Mac") + deviceNameSuffix },
            personName: NSFullUserName().isEmpty ? nil : NSFullUserName(),
            monitorFactory: monitorFactory,
            marksDownload: DownloadMark.add
        )
        services = AppServices(
            profile: profile,
            system: system,
            machine: machine,
            profileExpiry: { ProvisioningProfile.expirationDate(of: ProvisioningProfile.embeddedURL) },
            installedFonts: InstalledFonts(center: fontChanges),
            companionApp: companionApp,
            checksGrammar: PlatformWords.checksGrammar,
            clock: clock,
            tagClock: tagClock,
            storage: storage,
            conflictVersions: conflictVersions,
            trash: trash,
            summarizer: summarizer
        )
        editor = EditorServices(printer: printer, editorContextMenu: EditorContextMenu.items, system: system)
        self.updateHelper = updateHelper
        updateManager = updates ?? .make(for: profile, helper: updateHelper)
    }

    /// The iOS app's App Store listing; Settings offers the app once this is set.
    private static let iOSAppStoreURL: URL? = nil

    static let companionApp = iOSAppStoreURL.map { url in
        CompanionApp(
            name: "Markneat for iPhone and iPad",
            pitch: "Your iCloud workspaces, on the go.",
            actionTitle: "View in the App Store",
            url: url,
            pageDescription: "Which app opens Markdown files, and Markneat for iPhone and iPad."
        )
    }

    /// Saves everything, then asks before quitting over edits that wouldn't save. Returns whether to quit, once an
    /// update waiting on this quit has started installing, or been put back (`UpdatesModel.quitDecided`).
    func prepareToQuit() async -> Bool {
        let unsaved = await services.lifecycle.saveEverything()
        let shouldQuit = unsaved.isEmpty || system.confirmQuitLosingEdits(fileNames: unsaved.map(\.url.lastPathComponent))
        return updates.quitDecided(shouldQuit)
    }
}
