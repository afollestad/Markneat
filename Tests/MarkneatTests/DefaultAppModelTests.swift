import Foundation
import MarkneatKit
import Testing

@testable import Markneat

/// Settings ▸ General's default-app status.
@MainActor
struct DefaultAppModelTests {
    @Test
    func makeDefaultUpdatesTheStatusOrSaysWhyNot() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = DefaultAppModel(system: app.system)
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
        let model = DefaultAppModel(system: app.system)
        app.system.isDefaultMarkdownApp = true
        model.refresh()
        #expect(model.isDefaultMarkdownApp)
    }
}
