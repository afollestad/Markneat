@testable import MarkneatAppCore
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit
@testable import MarkneatUI

/// The sidebar's sign of sync at work, from what either transport reports.
@MainActor
struct ICloudSyncModelActivityTests {
    private let delay = ICloudSyncModel.activityDelay
    private let hold = ICloudSyncModel.activityHold

    private func started(_ app: TestApp, shared: StubSyncTransport? = nil) async throws -> (ICloudSyncModel, StubSyncTransport) {
        let transport = StubSyncTransport()
        transport.fetchesWhole = true
        let sync = WorkspaceSync.stubbed(for: app, transport: transport, sharedTransport: shared)
        let model = ICloudSyncModelTests().model(app, sync: sync)
        model.start()
        try await waitUntil {
            if case .upToDate = sync.status { transport.delegate != nil } else { false }
        }
        if let shared {
            try await waitUntil { shared.delegate != nil }
        }
        return (model, transport)
    }

    @Test
    func activityEndingBeforeTheDelayNeverShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, transport) = try await started(app)
        let start = app.clock.now

        transport.delegate?.transport(isActive: true)
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay - .milliseconds(1))
        transport.delegate?.transport(isActive: false)
        #expect(model.activityTask == nil)
        app.clock.advance(by: hold * 2)

        #expect(!model.showsActivity)
        #expect(SidebarSyncStatus.symbol(for: model) != "arrow.triangle.2.circlepath.icloud")
    }

    @Test
    func activityShowsAfterTheDelayAndHoldsPastItsEnd() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, transport) = try await started(app)
        let start = app.clock.now

        transport.delegate?.transport(isActive: true)
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay)
        await app.clock.waitForSleep(until: start.advanced(by: delay + hold))
        #expect(model.showsActivity)
        #expect(SidebarSyncStatus.isAtWork(model))
        #expect(SidebarSyncStatus.description(of: model) == "Syncing with iCloud")

        transport.delegate?.transport(isActive: false)
        #expect(model.showsActivity)
        app.clock.advance(by: hold)
        try await waitUntil { !model.showsActivity }
    }

    @Test
    func aQuickSyncKeepsShowingWhereSyncStood() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, _) = try await started(app)
        let sync = try #require(model.sync)

        sync.status = .syncing
        #expect(SidebarSyncStatus.symbol(for: model) == "checkmark.icloud")
        #expect(SidebarSyncStatus.description(of: model) == "Up to date with iCloud")
        sync.status = .upToDate(.now)

        #expect(model.activityTask == nil)
        #expect(!model.showsActivity)
    }

    @Test
    func aLongSyncTurnsTheArrowsAfterTheDelay() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, _) = try await started(app)
        let sync = try #require(model.sync)
        let start = app.clock.now

        sync.status = .syncing
        #expect(!SidebarSyncStatus.isAtWork(model))
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay)
        try await waitUntil { model.showsActivity }

        #expect(SidebarSyncStatus.symbol(for: model) == "arrow.triangle.2.circlepath.icloud")
        #expect(SidebarSyncStatus.isAtWork(model))
    }

    @Test
    func aRetryAfterAFailureKeepsItsWarning() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, _) = try await started(app)
        let sync = try #require(model.sync)

        sync.status = .failed("Offline")
        sync.status = .syncing

        #expect(SidebarSyncStatus.symbol(for: model) == "exclamationmark.icloud")
        #expect(SidebarSyncStatus.description(of: model).contains("needs attention"))
    }

    @Test
    func aWarningDuringTheHoldStaysStill() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, _) = try await started(app)
        let sync = try #require(model.sync)
        let start = app.clock.now

        sync.status = .syncing
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay)
        try await waitUntil { model.showsActivity }
        sync.status = .failed("Offline")

        #expect(model.showsActivity, "Held")
        #expect(SidebarSyncStatus.symbol(for: model) == "exclamationmark.icloud")
        #expect(!SidebarSyncStatus.isAtWork(model))
    }

    @Test
    func theFirstSyncAfterTurningSyncOnShowsStillArrows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, _) = try await started(app)
        let sync = try #require(model.sync)

        sync.status = .off
        sync.status = .syncing

        #expect(SidebarSyncStatus.symbol(for: model) == "arrow.triangle.2.circlepath.icloud")
        #expect(!SidebarSyncStatus.isAtWork(model))
    }

    @Test
    func activityOutlastingTheHoldEndsWithIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (model, transport) = try await started(app)
        let start = app.clock.now

        transport.delegate?.transport(isActive: true)
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay)
        await app.clock.waitForSleep(until: start.advanced(by: delay + hold))
        app.clock.advance(by: hold)
        try await waitUntil { model.activityTask == nil }
        #expect(model.showsActivity)

        transport.delegate?.transport(isActive: false)
        #expect(!model.showsActivity)
    }

    @Test
    func eitherTransportKeepsItGoingAndStoppingSyncEndsIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let shared = StubSyncTransport()
        let (model, transport) = try await started(app, shared: shared)
        let start = app.clock.now

        transport.delegate?.transport(isActive: true)
        shared.delegate?.transport(isActive: true)
        transport.delegate?.transport(isActive: false)
        await app.clock.waitForSleep(until: start.advanced(by: delay))
        app.clock.advance(by: delay)
        await app.clock.waitForSleep(until: start.advanced(by: delay + hold))
        app.clock.advance(by: hold)
        try await waitUntil { model.activityTask == nil }
        #expect(model.showsActivity, "The shared transport is still at work")
        // Both transports at work as sync stops.
        transport.delegate?.transport(isActive: true)

        model.setSyncsWorkspaces(false)
        model.setSyncsSettings(false)
        #expect(!model.showsActivity)
    }
}
