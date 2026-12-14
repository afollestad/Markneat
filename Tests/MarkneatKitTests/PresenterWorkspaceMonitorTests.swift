import Foundation
import Observation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

@MainActor
struct PresenterWorkspaceMonitorTests {
    @Test
    func coordinatedChangesArriveAsEvents() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let log = EventLog()
        let monitor = PresenterWorkspaceMonitor(url: folder.url, latency: 0, onChange: log.append)
        defer { monitor.stop() }
        let root = FileTreeLister.realPath(of: folder.url)

        let note = folder.url.appendingPathComponent("Note.md")
        try CoordinatedFiles.write(Data("a".utf8), to: note)
        try await waitUntil { log.events.contains { $0.path == root + "/Note.md" && $0.changesListing } }

        try CoordinatedFiles.move(note, to: folder.url.appendingPathComponent("Moved.md"))
        try await waitUntil { log.events.contains { $0.path == root + "/Moved.md" && $0.flags.contains(.renamed) } }
    }

    @Test
    func suspendingStopsPresentingAndResumingAsksForARescan() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let log = EventLog()
        let monitor = PresenterWorkspaceMonitor(url: folder.url, latency: 0, onChange: log.append)
        defer { monitor.stop() }

        monitor.suspend()
        #expect(!NSFileCoordinator.filePresenters.contains { $0 === monitor })
        monitor.resume()
        #expect(NSFileCoordinator.filePresenters.contains { $0 === monitor })

        let root = FileTreeLister.realPath(of: folder.url)
        try await waitUntil { log.events.contains { $0.path == root && $0.flags.contains(.mustRescan) } }
    }
}

@MainActor
@Observable
private final class EventLog {
    var events: [WorkspaceFileEvent] = []

    func append(_ batch: [WorkspaceFileEvent]) {
        events += batch
    }
}
