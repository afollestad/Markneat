import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

extension WorkspaceSyncTests {
    @Test
    func theBackgroundSendsWhatChangedAndTheForegroundFetches() async throws {
        let monitor = SuspendingMonitor()
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", monitorFactory: { _, _ in monitor })
        defer { phone.cleanUp() }
        await phone.start()
        await syncBoth()
        await phone.sync()

        // No monitor event and no sync: going to the background alone finds the change and sends it.
        try phone.write("# Trip\n", "Trip.md")
        await phone.sync.enterBackground()
        #expect(monitor.isSuspended)
        #expect(phone.sync.movePresenter == nil)
        await macA.sync()
        #expect(macA.read("Trip.md") == "# Trip\n")

        try macA.write("# Trip\n\nPacked.\n", "Trip.md")
        await macA.sync()
        await phone.sync.enterForeground()
        #expect(!monitor.isSuspended)
        #expect(phone.read("Trip.md") == "# Trip\n\nPacked.\n")

        // Moves are heard again.
        let heard = phone.sync.movesHeard
        _ = try FileOperations(trash: phone.profile.trash).rename(phone.folder().appendingPathComponent("Trip.md"), to: "Lisbon")
        try await waitUntil { phone.sync.movesHeard > heard }
    }

    @Test
    func aChangeTheSuspendedMonitorMissesGoesWhenSent() async throws {
        let monitor = SuspendingMonitor()
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", monitorFactory: { _, _ in monitor })
        defer { phone.cleanUp() }
        await phone.start()
        await syncBoth()
        await phone.sync()
        await phone.sync.enterBackground()

        try phone.write("Buy milk\n", "Buy milk.md")
        await phone.sync.sendChanges(in: .notes)

        await macA.sync()
        #expect(macA.read("Buy milk.md") == "Buy milk\n")
    }

    @Test
    func theHostHearsWhatTheMonitorHears() async throws {
        let monitor = SuspendingMonitor()
        let phone = SyncTestMac(cloud: cloud, name: "iPhone", monitorFactory: { _, report in
            monitor.report = report
            return monitor
        })
        defer { phone.cleanUp() }
        await phone.start()
        let events = [WorkspaceFileEvent(path: "/w/Trip.md", flags: .modified)]
        let report = try #require(monitor.report)

        report(events)

        #expect(phone.host.heard == [events])
    }

    @Test
    func theBackgroundWaitsForASyncUnderWay() async throws {
        await syncBoth()
        var leaving: Task<String?, Never>?
        macA.transport.afterDelivering = { [macA, cloud] in
            macA.transport.afterDelivering = nil
            _ = try? macA.write("# Trip\n", "Trip.md")
            leaving = Task {
                await macA.sync.enterBackground()
                return cloud.files(in: .notes)["Trip.md"]
            }
            try? await waitUntil { !macA.sync.syncWaiters.isEmpty }
            #expect(!macA.sync.syncWaiters.isEmpty)
        }

        await macA.sync.syncNow()

        #expect(await leaving?.value == "# Trip\n")
    }
}

@MainActor
private final class SuspendingMonitor: WorkspaceChangeMonitor {
    private(set) var isSuspended = false
    var report: (@MainActor ([WorkspaceFileEvent]) -> Void)?

    func stop() {}

    func suspend() {
        isSuspended = true
    }

    func resume() {
        isSuspended = false
    }
}
