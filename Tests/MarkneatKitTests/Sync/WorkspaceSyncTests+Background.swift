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
        await macA.sync()
        #expect(macA.read("Trip.md") == "# Trip\n")

        try macA.write("# Trip\n\nPacked.\n", "Trip.md")
        await macA.sync()
        await phone.sync.enterForeground()
        #expect(!monitor.isSuspended)
        #expect(phone.read("Trip.md") == "# Trip\n\nPacked.\n")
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

private final class SuspendingMonitor: WorkspaceChangeMonitor {
    private(set) var isSuspended = false

    func stop() {}

    func suspend() {
        isSuspended = true
    }

    func resume() {
        isSuspended = false
    }
}
