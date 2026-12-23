import Foundation
@testable import MarkneatAppCore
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

    @Test
    func hidingTheCompanionAppLastsAndRestoresGeneralsDescription() {
        let companion = CompanionApp(
            name: "Markneat for iPhone and iPad",
            pitch: "Pitch",
            actionTitle: "View in the App Store",
            url: URL(filePath: "/"),
            pageDescription: "Which app opens Markdown files, and Markneat for iPhone and iPad."
        )
        let app = TestApp(companionApp: companion)
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        #expect(model.description(of: .general) == "Which app opens Markdown files, and Markneat for iPhone and iPad.")

        model.hideCompanionApp()
        #expect(model.companionApp == nil)
        #expect(model.description(of: .general) == SettingsPage.general.description)
        #expect(SettingsStore(preferences: app.profile.preferences).settings.hidesCompanionApp)
    }
}
