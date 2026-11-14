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
