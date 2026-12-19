import MarkneatAppCore
import MarkneatKit
import MarkneatWidgetData
import MarkneatWidgetIntents
import WatchKit

/// What only the watch app has, beside the `AppServices` every app shares.
final class WatchServices {
    /// `nil` in the app hosting the watch's tests, which build their own over test storage: the app's would show, and
    /// could change, this watch's own workspaces.
    static let shared: WatchServices? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return nil
        }
        // The iOS app's group, which this watch holds a container of its own for, so the complications read the same.
        guard let group = WidgetEnvironment.main?.appGroup, let profile = AppStorageProfile.appGroup(group, systemTrash: nil) else {
            fatalError("No App Group to open; check MarkneatAppGroup and MarkneatURLScheme in iOS/project.yml, and the entitlements.")
        }
        let watch = WatchServices(profile: profile)
        NewNoteRequests.handler = { [services = watch.services] key in
            services.router.follow(.new(workspace: key))
        }
        return watch
    }()

    let services: AppServices
    let system: WatchSystem
    let browsing: WorkspaceBrowsing

    init(profile: AppStorageProfile, system: WatchSystem = WatchSystem()) {
        self.system = system
        let machine = SyncMachine(
            // Without the container, watchOS's CloudKit reports `missingEntitlement`, where the Mac's `CKContainer` traps.
            isEntitled: true,
            deviceName: { WKInterfaceDevice.current().name },
            personName: nil,
            monitorFactory: PresenterWorkspaceMonitor.factory
        )
        services = AppServices(
            profile: profile,
            system: system,
            machine: machine,
            profileExpiry: { nil },
            installedFonts: InstalledFonts(),
            companionApp: nil,
            checksGrammar: false,
            // watchOS has no on-device model: rows show their excerpts.
            summarizer: UnavailableSummarizer()
        )
        browsing = WorkspaceBrowsing(services: services)
        // Before sync can trash anything: with no system Trash, the files it deletes stay in Recently Deleted until this.
        profile.recentlyDeleted.purgeExpired()
        services.onOrphanedEdits = { [services] session, access in
            Task { await services.lifecycle.resolveOrphaned(session, holding: access) }
        }
    }
}
