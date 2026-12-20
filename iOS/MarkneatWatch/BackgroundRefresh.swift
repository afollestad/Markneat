import Foundation
import WatchKit

/// The background refreshes watchOS grants a few times an hour while one of the app's complications is on the face,
/// which bring what they show up to date without the app being opened.
enum BackgroundRefresh {
    /// The refresh's `userInfo`, which `.backgroundTask(.appRefresh(_:))` matches.
    static let identifier = "refresh"
    /// watchOS runs at most four an hour.
    private static let interval: TimeInterval = 15 * 60

    /// Replaces the refresh scheduled before, which watchOS keeps only one of.
    static func schedule() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: Date(timeIntervalSinceNow: interval),
            userInfo: identifier as NSString
        ) { _ in }
    }

    /// Fetches what changed, then writes what the complications show.
    static func run() async {
        guard let watch = WatchServices.shared else {
            return
        }
        // First, so one that runs out of time still has another to come.
        schedule()
        let services = watch.services
        let held = watch.holdingTime("Refreshing") {
            // Also before syncing, which can outlast the refresh: a push may have synced changes while no monitor heard.
            await services.widgets?.refresh()
            await services.iCloud.syncAndWait()
            await services.widgets?.refresh()
            // As backgrounding does: watchOS may end the app while it's suspended.
            await services.summaries.flush()
            services.iCloud.flush()
        }
        // watchOS counts the refresh done once this returns, which it must by the time it takes the time back; an
        // `AsyncStream` also ends as SwiftUI cancels this task.
        for await _ in held {}
    }
}
