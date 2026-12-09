import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A row's task count: read with its summary, and its open editor's while one holds the file.
extension DocumentSummariesTests {
    private func changed(_ summaries: DocumentSummaries, _ path: String) async {
        let reads = reader.contentReads
        summaries.filesChanged([WorkspaceFileEvent(path: path, flags: [.modified])])
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(10))
        // The woken check requests its read on the main actor, after which `settled()` waits for it.
        for _ in 0..<1_000 where summaries.pendingChecks > 0 {
            await Task.yield()
        }
        await summaries.settled()
        #expect(reader.contentReads > reads)
    }

    @Test
    func aRowsTasksFollowItsFile() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 1, total: 3))
        let (summary, watch) = try shown(summaries, "A.md")
        #expect(summary.tasks == .none)
        await summaries.settled()
        #expect(summary.tasks == TaskProgress(done: 1, total: 3))

        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 3, total: 3))
        await changed(summaries, "/w/A.md")
        #expect(summary.tasks == TaskProgress(done: 3, total: 3))
        #expect(summary.state == .text("Hello."))
        watch.end()
    }

    @Test
    func anEditorsCountStandsInForTheFileUntilItLetsGo() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 0, total: 2))
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        summaries.setLiveTasks(TaskProgress(done: 2, total: 2), for: "/w/A.md")
        #expect(summary.tasks == TaskProgress(done: 2, total: 2))

        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 1, total: 2))
        await changed(summaries, "/w/A.md")
        #expect(summary.tasks == TaskProgress(done: 2, total: 2))

        // Saved as the editor lets go: the read before it is older.
        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 0, total: 2))
        summaries.setLiveTasks(nil, for: "/w/A.md")
        #expect(summary.tasks == TaskProgress(done: 2, total: 2))
        await summaries.settled()
        #expect(summary.tasks == TaskProgress(done: 0, total: 2))
        watch.end()
    }

    /// The editor reports as the note loads, which can be before its row's first read.
    @Test
    func anEditorsCountBeforeTheFirstReadKeepsTheLineHeld() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.", tasks: TaskProgress(done: 1, total: 2))
        let (summary, watch) = try shown(summaries, "A.md")
        summaries.setLiveTasks(TaskProgress(done: 1, total: 2), for: "/w/A.md")
        #expect(summary.state == .pending)
        #expect(summary.tasks == TaskProgress(done: 1, total: 2))
        await summaries.settled()
        #expect(summary.state == .text("Hello."))
        watch.end()
    }

    @Test
    func anEditorsCountMovesWithItsFile() async throws {
        let summaries = makeSummaries()
        reader.set("/w/Folder/A.md", text: "Hello.", tasks: TaskProgress(done: 0, total: 1))
        summaries.setLiveTasks(TaskProgress(done: 1, total: 1), for: "/w/Folder/A.md")

        summaries.itemMoved(from: "/w/Folder", to: "/w/Moved")
        let moved = try #require(summaries.summary(for: node("Moved/A.md")))
        #expect(moved.tasks == TaskProgress(done: 1, total: 1))
        let left = try #require(summaries.summary(for: node("Folder/A.md")))
        #expect(left.tasks == .none)
    }
}
