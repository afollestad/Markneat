import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The Settings window: wide, with the pages listed on the side, and narrow, with them as a strip of chips.
extension SnapshotTests {
    @Test
    @MainActor
    func settingsWide() {
        let app = TestApp()
        defer { app.cleanUp() }
        assertBothAppearances(SettingsScreen(model: SettingsModel(services: app.services)), size: CGSize(width: 760, height: 820))
    }

    @Test
    @MainActor
    func settingsCompact() {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.page = .editing
        assertBothAppearances(SettingsScreen(model: model), size: CGSize(width: 460, height: 420))
    }
}

/// Settings ▸ General: Make Default, with why it last failed, and the status once Markneat opens Markdown files.
extension SnapshotTests {
    @Test
    @MainActor
    func settingsGeneralAsksToBeTheDefault() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.page = .general
        app.system.makeDefaultError = DefaultAppFailure()
        await model.makeDefaultMarkdownApp()
        assertBothAppearances(SettingsScreen(model: model), size: CGSize(width: 760, height: 300))
    }

    @Test
    @MainActor
    func settingsGeneralIsTheDefault() {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.isDefaultMarkdownApp = true
        let model = SettingsModel(services: app.services)
        model.page = .general
        assertBothAppearances(SettingsScreen(model: model), size: CGSize(width: 760, height: 300))
    }
}

/// A failure whose text is the same in every language, unlike Foundation's own errors.
private struct DefaultAppFailure: LocalizedError {
    var errorDescription: String? { "Launch Services couldn't change the default app." }
}

/// The Settings window's own window.
extension SnapshotTests {
    /// It comes to the Space the person is in, over a workspace window in full screen too, rather than taking them to the
    /// Space it was left open in.
    @Test
    @MainActor
    func settingsJoinsTheActiveSpace() {
        let app = TestApp()
        defer { app.cleanUp() }
        let frame = CGRect(x: -3000, y: -3000, width: 760, height: 620)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SettingsWindow(services: app.services))
        window.layoutIfNeeded()
        #expect(window.collectionBehavior.contains(.moveToActiveSpace))
    }
}

/// Settings ▸ iCloud with each choice it can ask for open: another account, a workspace deleted elsewhere, and one
/// kept here.
extension SnapshotTests {
    @Test
    @MainActor
    func settingsICloud() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let sync = WorkspaceSync.stubbed(for: app)
        sync.status = .accountChanged
        sync.awaitingConfirmation = [work.id]
        sync.detachedWorkspaces = [.notes]
        sync.issues = ["“Big.mov” is larger than 50 MB, so it stays on this Mac."]
        let iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        let model = SettingsModel(services: app.services, iCloud: iCloud)
        model.page = .iCloud
        assertBothAppearances(SettingsScreen(model: model), size: CGSize(width: 760, height: 1_000))
    }
}
