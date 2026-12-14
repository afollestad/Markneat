import Foundation

@testable import Markneat
@testable import MarkneatKit

/// An iCloud with nothing in it, which takes whatever is sent: enough for the app's side of sync, which the Kit's
/// multi-Mac tests cover in depth.
@MainActor
final class StubSyncTransport: SyncTransport {
    weak var delegate: (any SyncTransportDelegate)?
    var account: String? = "account"
    private(set) var started = 0
    private(set) var stopped = 0

    func accountID() async throws -> String? {
        account
    }

    func start(with state: Data?, account: String) {
        started += 1
    }

    func stop() {
        stopped += 1
    }

    func enqueue(_ changes: [SyncPendingChange]) {}

    func cancelPending(in zone: SyncZone) {}

    func fetchChanges() async {
        delegate?.transportDidFinishFetching(wasWhole: false)
    }

    func sendChanges() async {}

    func resetState() {}
}

extension WorkspaceSync {
    /// Sync over `app`'s storage through a stub iCloud.
    static func stubbed(
        for app: TestApp,
        transport: StubSyncTransport = StubSyncTransport(),
        sharedTransport: StubSyncTransport? = nil,
        monitorFactory: WorkspaceChangeMonitorFactory? = nil
    ) -> WorkspaceSync {
        WorkspaceSync(
            registry: app.services.workspaces,
            settings: app.services.settings,
            host: nil,
            transport: transport,
            directory: app.services.profile.syncDirectory,
            trash: app.services.profile.trash,
            deviceName: "Test Mac",
            monitorFactory: monitorFactory,
            sleep: { _ in throw CancellationError() },
            sharedTransport: sharedTransport
        )
    }
}
