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
        #if DEBUG
        if let demo = DemoLaunch.current {
            let watch = WatchServices(profile: .demo())
            demo.prepare(watch.services)
            // The browser takes it as it starts, as it would a complication's link.
            if let file = demo.scene.shownFile {
                watch.services.router.show(.internal(.notes), selecting: file)
            }
            return watch
        }
        // Opened any other way, the demo copy would run as an ordinary app over an App Group it has no claim to.
        if Bundle.main.bundleIdentifier == DemoLaunch.bundleIdentifier {
            fatalError("The Markneat demo runs only through scripts/watch/run.sh --demo and scripts/watch/screenshots.sh, which name a scene.")
        }
        #endif
        // The iOS app's group, which this watch holds a container of its own for, so the complications read the same.
        guard let group = WidgetEnvironment.main?.appGroup, let profile = AppStorageProfile.appGroup(group, systemTrash: nil) else {
            fatalError("No App Group to open; check MarkneatAppGroup and MarkneatURLScheme in iOS/project.yml, and the entitlements.")
        }
        let watch = WatchServices(profile: profile)
        watch.services.widgets?.start()
        NewNoteRequests.handler = { [services = watch.services] key in
            services.router.follow(.new(workspace: key))
        }
        NewNoteWithTextRequests.handler = { [watch] text, key throws(NoteWritingError) in
            let written = try await watch.services.writeNote(text, inWorkspace: key)
            watch.holdingTime("Sending") { await watch.services.iCloud.sendChanges(in: written.workspace) }
            return written.note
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

extension WatchServices {
    /// Runs `work`, asking watchOS to keep the app running until it ends. Should the time run out first, Markneat stops
    /// following files and sync writes what it holds only in memory before watchOS suspends the app, and `work` goes on at
    /// its next wake. The stream ends with `work`, or as the time runs out.
    @discardableResult
    func holdingTime(_ reason: String, for work: @escaping @MainActor () async -> Void) -> AsyncStream<Void> {
        let (ended, ending) = AsyncStream<Void>.makeStream()
        let finished = DispatchSemaphore(value: 0)
        Task {
            await work()
            finished.signal()
            ending.finish()
        }
        // The activity lasts as long as its first call's block, run on a queue of its own: until the work ends.
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { [services] expired in
            if expired {
                // Before returning, after which watchOS may suspend the app; the main thread isn't the one waiting.
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        services.lifecycle.stopFollowingFiles()
                        // Sync may still be sending, past where it writes what it holds only in memory.
                        services.iCloud.flush()
                    }
                }
                ending.finish()
            } else {
                finished.wait()
            }
        }
        return ended
    }
}
