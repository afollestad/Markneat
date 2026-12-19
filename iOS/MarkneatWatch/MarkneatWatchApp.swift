import MarkneatAppCore
import SwiftUI
import WatchKit

@main
struct MarkneatWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate

    var body: some Scene {
        WindowGroup {
            if let watch = WatchServices.shared {
                RootScreen(services: watch.services, system: watch.system)
                    .onOpenURL { watch.services.router.openLink($0) }
            }
        }
    }
}

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    private var isInBackground = false

    /// Sync starts with the app, not its scene: a push launches it in the background, and CloudKit's sync engine takes the
    /// push only once it runs.
    func applicationDidFinishLaunching() {
        guard let services = WatchServices.shared?.services else {
            return
        }
        if services.iCloud.isAvailable {
            WKApplication.shared().registerForRemoteNotifications()
        }
        services.iCloud.start()
        // A foreground launch is still inactive here.
        if WKApplication.shared().applicationState == .background {
            enterBackground()
        }
    }

    /// watchOS suspends an app that's only inactive, as when the wrist drops, without backgrounding it first, and ends
    /// one suspended while presenting files other processes reach (`PresenterWorkspaceMonitor`).
    func applicationWillResignActive() {
        enterBackground()
    }

    func applicationDidBecomeActive() {
        guard isInBackground, let services = WatchServices.shared?.services else {
            return
        }
        isInBackground = false
        services.lifecycle.enterForeground()
    }

    private func enterBackground() {
        guard !isInBackground, let services = WatchServices.shared?.services else {
            return
        }
        isInBackground = true
        let finished = DispatchSemaphore(value: 0)
        Task {
            await services.lifecycle.enterBackground()
            finished.signal()
        }
        // The activity lasts as long as its first call's block, run on a queue of its own: until the work ends.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Saving") { expired in
            if expired {
                // Before returning, after which watchOS may suspend the app; the main thread isn't the one waiting.
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        services.lifecycle.stopFollowingFiles()
                        // Sync may still be sending, past where it writes what it holds only in memory.
                        services.iCloud.flush()
                    }
                }
            } else {
                finished.wait()
            }
        }
    }
}
