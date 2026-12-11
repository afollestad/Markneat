import Foundation
import Testing

@testable import MarkneatKit
@testable import MarkneatKitMac
import MarkneatTestSupport

@MainActor
struct WorkspaceChangeMonitorTests {
    @Test
    func reportsFilesCreatedInTheFolder() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (stream, continuation) = AsyncStream.makeStream(of: [WorkspaceFileEvent].self)
        let monitor = try #require(FSEventsWorkspaceMonitor(url: folder.url, latency: 0.05) { continuation.yield($0) })
        defer { monitor.stop() }

        try folder.write("hello", to: "New.md")
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            continuation.finish()
        }
        defer { timeout.cancel() }
        var created: WorkspaceFileEvent?
        for await events in stream {
            created = events.first { $0.path.hasSuffix("/New.md") && $0.flags.contains(.created) }
            if created != nil {
                break
            }
        }
        #expect(created?.changesListing == true)
        // FSEvents' paths and the tree's real paths agree, `/private/var` and all.
        var tree = FileTree(root: folder.url)
        try tree.load("")
        #expect(tree.foldersAffected(by: created.map { [$0] } ?? []) == [""])
    }
}
