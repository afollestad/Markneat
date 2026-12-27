import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

@MainActor
struct WorkspaceBrowsingTests {
    @Test
    func startsOnTheLastUsedWorkspace() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        app.services.workspaces.markUsed(trips.id)
        let browsing = WorkspaceBrowsing(services: app.services)

        browsing.start()

        #expect(browsing.browser?.workspace == .internal(trips.id))
        await browsing.browser?.deactivate()
    }

    /// Launched in the background before the watch's first unlock.
    @Test
    func waitsForTheLastUsedWorkspaceToRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        app.services.workspaces.markUsed(trips.id)
        app.services.workspaceState.setPinned(true, "Lisbon.md", in: .internal(trips.id))
        let launched = try app.launchedBeforeFirstUnlock()
        let browsing = WorkspaceBrowsing(services: launched.services)
        browsing.start(isActive: false)
        #expect(browsing.browser == nil)

        try app.unlockDevice()
        browsing.start(isActive: true)
        let browser = try #require(browsing.browser)
        #expect(browser.workspace == .internal(trips.id))
        #expect(browser.pinnedPaths == ["Lisbon.md"])
        await browser.deactivate()
    }

    @Test
    func aWidgetsNewNoteGoesToTheLastUsedWorkspaceThoughItWasntReadAtLaunch() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        app.services.workspaces.markUsed(trips.id)
        app.services.workspaceState.setPinned(true, "Lisbon.md", in: .internal(trips.id))
        let launched = try app.launchedBeforeFirstUnlock()
        let browsing = WorkspaceBrowsing(services: launched.services)
        browsing.start(isActive: false)

        try app.unlockDevice()
        launched.services.router.follow(.new(workspace: nil))
        browsing.start(isActive: true)

        let browser = try #require(browsing.browser)
        #expect(browser.workspace == .internal(trips.id))
        await browser.deactivate()
    }

    @Test
    func aRouterRequestForAnotherWorkspaceShowsItThere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        let browsing = WorkspaceBrowsing(services: app.services)
        browsing.start()

        app.services.router.show(.internal(trips.id), selecting: "Lisbon.md")

        let browser = try #require(browsing.browser)
        #expect(browser.workspace == .internal(trips.id))
        #expect(browser.takeRequest() == .select("Lisbon.md"))
        await browser.deactivate()
    }

    @Test
    func openingAnotherWorkspaceLetsGoOfTheOneBefore() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let trips = try app.services.workspaces.create(named: "Trips")
        let browsing = WorkspaceBrowsing(services: app.services)
        browsing.start()
        let notes = try #require(browsing.browser)
        #expect(notes.workspace == .internal(.notes))

        browsing.open(trips)

        #expect(browsing.browser?.workspace == .internal(trips.id))
        #expect(app.services.workspaces.lastUsedID == trips.id)
        #expect(app.services.windows.model(for: .internal(.notes)) == nil)
        await browsing.browser?.deactivate()
    }

    @Test
    func aWorkspaceMadeHereShowsAtOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let browsing = WorkspaceBrowsing(services: app.services)
        browsing.start()

        #expect(browsing.create(named: "Trips") == nil)

        let trips = try #require(browsing.workspaces.first { $0.name == "Trips" })
        #expect(browsing.browser?.workspace == .internal(trips.id))
        await browsing.browser?.deactivate()
    }

    @Test
    func aWorkspaceRemovedElsewhereGivesWayToTheLastUsedOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = AppSyncHost(services: app.services)
        let trips = try app.services.workspaces.create(named: "Trips")
        let browsing = WorkspaceBrowsing(services: app.services)
        browsing.start()
        browsing.open(trips)

        try app.services.workspaces.removeSynced(trips.id)
        host.workspaceRemoved(trips.id)

        #expect(browsing.browser?.workspace == .internal(.notes))
        #expect(app.services.windows.model(for: .internal(trips.id)) == nil)
        await browsing.browser?.deactivate()
    }
}
