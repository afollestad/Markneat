import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import MarkneatWidgetData
import MarkneatWidgetIntents
import UIKit

/// What only the iOS app has, beside the `AppServices` both apps share.
final class MobileServices {
    /// `nil` in the app hosting `MarkneatMobileTests`, which build their own over test storage: the app's would show, and
    /// could change, this device's own workspaces.
    static let shared: MobileServices? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return nil
        }
        #if DEBUG
        if let demo = DemoLaunch.current {
            let mobile = MobileServices(profile: .demo(), summarizer: UnavailableSummarizer())
            demo.prepare(mobile.services)
            return mobile
        }
        // Opened any other way, the demo copy would run as an ordinary app over an App Group it has no claim to.
        if Bundle.main.bundleIdentifier == DemoLaunch.bundleIdentifier {
            fatalError("The Markneat demo runs only through scripts/ios/run.sh --demo and scripts/ios/screenshots.sh, which name a scene.")
        }
        #endif
        // The group the widgets read too, so the two can't disagree.
        guard let group = WidgetEnvironment.main?.appGroup, let profile = AppStorageProfile.appGroup(group, systemTrash: SystemTrash()) else {
            fatalError("No App Group to open; check MarkneatAppGroup and MarkneatURLScheme in iOS/project.yml, and the entitlements.")
        }
        let mobile = MobileServices(profile: profile)
        mobile.services.widgets?.start()
        NewNoteRequests.handler = { [services = mobile.services] key in
            services.router.follow(.new(workspace: key))
        }
        NewNoteWithTextRequests.handler = { [mobile] text, key throws(NoteWritingError) in
            let written = try await mobile.services.writeNote(text, inWorkspace: key)
            mobile.sendChanges(in: written.workspace)
            return written.note
        }
        return mobile
    }()

    let services: AppServices
    let editor: EditorServices
    private var observers: [any NSObjectProtocol] = []

    init(profile: AppStorageProfile, system: MobileSystem = MobileSystem(), summarizer: any DocumentSummarizer = SystemModelSummarizer()) {
        let machine = SyncMachine(
            // Without the container, iOS's CloudKit reports `missingEntitlement`, where the Mac's `CKContainer` traps.
            isEntitled: true,
            deviceName: { UIDevice.current.name },
            // iOS doesn't share the owner's name with apps.
            personName: nil,
            monitorFactory: PresenterWorkspaceMonitor.factory
        )
        services = AppServices(
            profile: profile,
            system: system,
            machine: machine,
            // iOS installs its profiles itself, and renews them before they lapse.
            profileExpiry: { nil },
            installedFonts: InstalledFonts(),
            // `#mac` shows the site's Mac page on an iPhone or iPad, which would otherwise get the iOS one.
            companionApp: URL(string: "https://markneat.af.codes/#mac").map { url in
                CompanionApp(
                    name: "Markneat for Mac",
                    pitch: "Your iCloud workspaces on the Mac, with a full keyboard and every window you need.",
                    actionTitle: "Learn More",
                    url: url,
                    pageDescription: "Markneat on the Mac."
                )
            },
            checksGrammar: PlatformWords.checksGrammar,
            summarizer: summarizer
        )
        editor = EditorServices(printer: MobilePrinter(system: system), editorContextMenu: EditorEditMenu.items, system: system)
        // Before any window can delete (`RecentlyDeletedTrash.purgeExpired()`).
        profile.recentlyDeleted.purgeExpired()
        services.onOrphanedEdits = { [services] session, access in
            Task { await services.lifecycle.resolveOrphaned(session, holding: access) }
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [services] _ in
                Task { @MainActor in
                    let task = BackgroundTask("Saving", for: services)
                    await services.lifecycle.enterBackground()
                    task.end()
                }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [services] _ in
                Task { @MainActor in
                    services.lifecycle.enterForeground()
                }
            }
        ]
    }
}

extension MobileServices {
    /// Sends what changed in `workspace` with the time iOS grants: Siri's note may come with the app in the background,
    /// which iOS suspends once the intent ends.
    func sendChanges(in workspace: WorkspaceRef) {
        let task = BackgroundTask("Sending", for: services)
        Task { [services] in
            await services.iCloud.sendChanges(in: workspace)
            task.end()
        }
    }
}

private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    /// The time iOS grants a backgrounded app before suspending it. Should it run out first, Markneat stops following files
    /// and sync writes what it holds only in memory.
    init(_ name: String, for services: AppServices) {
        // Left running out of time, iOS ends the app rather than suspending it.
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            services.lifecycle.stopFollowingFiles()
            // Sync may still be sending, past where it writes what it holds only in memory.
            services.iCloud.flush()
            self?.end()
        }
    }

    func end() {
        if id != .invalid {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
}
