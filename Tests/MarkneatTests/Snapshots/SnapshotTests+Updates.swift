import Foundation
import MarkneatKit
import MarkneatKitMac
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat

/// Settings ▸ Updates in each state, and the toolbar gear's badges.
extension SnapshotTests {
    private static let updatesSize = CGSize(width: settingsDetailWidth, height: 640)

    /// Settings' Updates page, over an updater that answers `lookup`.
    private func updatesScreen(_ app: TestApp) -> some View {
        let settings = app.services.settingsWindow
        settings.page = .updates
        // A fixed zone and locale, so "checked at" reads the same on every Mac.
        return SettingsDetail(model: settings)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
            .environment(\.locale, Locale(identifier: "en_US"))
    }

    @Test
    @MainActor
    func updatesUpToDate() async {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.current))
        defer { app.cleanUp() }
        await app.services.updates.check()
        assertBothAppearances(updatesScreen(app), size: Self.updatesSize)
    }

    @Test
    @MainActor
    func updatesAvailable() async {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer))
        defer { app.cleanUp() }
        await app.services.updates.check()
        assertBothAppearances(updatesScreen(app), size: Self.updatesSize)
    }

    @Test
    @MainActor
    func updatesDownloading() async throws {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, holdsDownload: true))
        defer { app.cleanUp() }
        let manager = app.services.updates.manager
        let download = Task { await app.services.updates.download() }
        try await waitUntil { manager.downloadState == .downloading(AppUpdateStubs.release, progress: 0.4) }
        assertBothAppearances(updatesScreen(app), size: Self.updatesSize)
        manager.cancelDownload()
        await download.value
    }

    @Test
    @MainActor
    func updatesReadyToInstall() async {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer))
        defer { app.cleanUp() }
        await app.services.updates.download()
        assertBothAppearances(updatesScreen(app), size: Self.updatesSize)
    }

    @Test
    @MainActor
    func updatesCheckFailed() async {
        let app = TestApp(updates: AppUpdateStubs.manager(.unavailable(.rateLimited(resetDate: nil))))
        defer { app.cleanUp() }
        await app.services.updates.check()
        assertBothAppearances(updatesScreen(app), size: Self.updatesSize)
    }

    @Test
    @MainActor
    func settingsGearBadges() {
        for badge in [AppUpdateBadgeState.none, .updateAvailable, .readyToInstall] {
            for colorScheme in [ColorScheme.light, .dark] {
                assertMacSnapshot(
                    // Icon only, as the toolbar shows it.
                    SettingsGearButton(badge: badge) {}.labelStyle(.iconOnly).padding(8),
                    size: CGSize(width: 48, height: 40),
                    named: "\(badge)-\(colorScheme == .dark ? "dark" : "light")",
                    colorScheme: colorScheme
                )
            }
        }
    }
}
