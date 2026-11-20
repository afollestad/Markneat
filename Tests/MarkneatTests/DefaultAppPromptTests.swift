import AppKit
import Testing

@testable import Markneat

/// Becoming the default Markdown app, from the first launch's question and from the Markneat menu.
@MainActor
struct DefaultAppPromptTests {
    /// The menu item says Markneat already is the default rather than asking to make it so.
    @Test
    func theMenuSaysWhenMarkneatAlreadyIsTheDefault() async {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.isDefaultMarkdownApp = true
        app.system.answersBecomeDefault = true
        await DefaultAppPrompt.ask(services: app.services)
        #expect(app.system.becomeDefaultQuestions == 0)
        #expect(!app.system.madeDefault)
        #expect(app.system.defaultAppNotices == ["already"])
    }

    /// A yes that macOS refuses says why, from the menu and from the first launch alike; a yes that works says nothing.
    @Test
    func aFailureAfterAYesSaysWhy() async {
        let app = TestApp()
        defer { app.cleanUp() }
        app.system.answersBecomeDefault = true
        app.system.makeDefaultError = CocoaError(.fileWriteNoPermission)
        await DefaultAppPrompt.runIfNeeded(services: app.services)
        await DefaultAppPrompt.ask(services: app.services)
        #expect(app.system.becomeDefaultQuestions == 2)
        #expect(app.system.defaultAppNotices.count == 2)
        #expect(app.system.defaultAppNotices.allSatisfy { $0.hasPrefix("failed: ") && $0.count > 10 })

        app.system.makeDefaultError = nil
        await DefaultAppPrompt.ask(services: app.services)
        #expect(app.system.isDefaultMarkdownApp)
        #expect(app.system.defaultAppNotices.count == 2)
    }

    /// The first launch asks once, and not at all when Markneat already is the default.
    @Test
    func theFirstLaunchAsksOnce() async {
        let app = TestApp()
        defer { app.cleanUp() }
        await DefaultAppPrompt.runIfNeeded(services: app.services)
        await DefaultAppPrompt.runIfNeeded(services: app.services)
        #expect(app.system.becomeDefaultQuestions == 1)
        #expect(app.system.defaultAppNotices.isEmpty)

        let already = TestApp()
        defer { already.cleanUp() }
        already.system.isDefaultMarkdownApp = true
        await DefaultAppPrompt.runIfNeeded(services: already.services)
        #expect(already.system.becomeDefaultQuestions == 0)
        #expect(already.system.defaultAppNotices.isEmpty)
    }

    /// Keeping another app when macOS asks is the person's answer, not a failure to report.
    @Test
    func aDeclineIsNoFailure() {
        #expect(LiveSystem.isDeclined(CocoaError(.userCancelled)))
        #expect(LiveSystem.isDeclined(NSError(domain: NSOSStatusErrorDomain, code: Int(userCanceledErr))))
        #expect(!LiveSystem.isDeclined(CocoaError(.fileWriteNoPermission)))
        #expect(!LiveSystem.isDeclined(NSError(domain: NSOSStatusErrorDomain, code: -50)))
    }
}
