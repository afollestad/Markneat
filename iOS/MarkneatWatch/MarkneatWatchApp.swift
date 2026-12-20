import MarkneatAppCore
import SwiftUI
import WatchKit

@main
struct MarkneatWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate

    var body: some Scene {
        WindowGroup {
            if let watch = WatchServices.shared {
                RootScreen(watch: watch)
                    .onOpenURL { watch.services.router.openLink($0) }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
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
        BackgroundRefresh.schedule()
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
        #if DEBUG
        if let services = WatchServices.shared?.services {
            DemoLaunch.current?.markShown(in: services)
        }
        #endif
        guard isInBackground, let services = WatchServices.shared?.services else {
            return
        }
        isInBackground = false
        services.lifecycle.enterForeground()
    }

    private func enterBackground() {
        guard !isInBackground, let watch = WatchServices.shared else {
            return
        }
        isInBackground = true
        watch.holdingTime("Saving") {
            await watch.services.lifecycle.enterBackground()
        }
    }
}
