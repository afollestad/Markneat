import Foundation
import MarkneatKit
import Testing

@testable import Markneat

/// The Settings window's model: its writes stamp settings for sync, and the General page's default-app status.
@MainActor
struct SettingsModelTests {
    @Test
    func makeDefaultUpdatesTheStatusOrSaysWhyNot() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        #expect(!model.isDefaultMarkdownApp)

        app.system.makeDefaultError = CocoaError(.fileWriteNoPermission)
        await model.makeDefaultMarkdownApp()
        #expect(!model.isDefaultMarkdownApp)
        #expect(model.defaultAppError != nil)
        #expect(!model.isMakingDefault)

        // The app has one model, so the failure goes once the window closes.
        model.windowClosed()
        #expect(model.defaultAppError == nil)

        app.system.makeDefaultError = nil
        await model.makeDefaultMarkdownApp()
        #expect(model.isDefaultMarkdownApp)
        #expect(model.defaultAppError == nil)
    }

    /// Another app, or the Markneat menu's own command, can change the default while Settings is open.
    @Test
    func refreshPicksUpAChangeMadeElsewhere() {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        app.system.isDefaultMarkdownApp = true
        model.refreshDefaultApp()
        #expect(model.isDefaultMarkdownApp)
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
