import MarkneatKit
import SwiftUI
import Testing

@testable import Markneat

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
