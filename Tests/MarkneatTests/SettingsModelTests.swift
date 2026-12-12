import Foundation
import MarkneatKit
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The Settings window's model: its writes stamp settings for sync, and the page history Back and Forward walk.
@MainActor
struct SettingsModelTests {
    @Test
    func backAndForwardRetraceVisitedPages() {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.page = .editing
        model.page = .editing
        model.show(.iCloud)
        #expect(model.backPages == [.appearance, .editing])

        model.goBack()
        model.goBack()
        #expect(model.page == .appearance)
        #expect(model.backPages.isEmpty)
        model.goForward()
        #expect(model.page == .editing)
        #expect(model.forwardPages == [.iCloud])

        model.page = .updates
        #expect(model.forwardPages.isEmpty)
        #expect(model.backPages == [.appearance, .editing])
    }

    @Test
    func reopeningTheWindowStartsAFreshPageHistory() {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.page = .editing
        model.page = .general
        model.goBack()
        model.windowOpened()
        #expect(model.page == .editing)
        #expect(model.backPages.isEmpty)
        #expect(model.forwardPages.isEmpty)
    }

    @Test
    func updatesGoThroughTheStoreWithSyncStamps() {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.update { $0.lineSpacing = 0.5 }
        #expect(app.services.settings.settings.lineSpacing == 0.5)
        #expect(app.services.settings.settings.editedAt[.lineSpacing] != nil)
    }
}
