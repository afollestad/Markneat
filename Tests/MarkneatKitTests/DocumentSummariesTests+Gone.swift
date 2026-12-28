import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Synchronization
import Testing

/// Files another app moved, or that a monitor missed at their old path as Markneat moved them.
extension DocumentSummariesTests {
    /// A row can still show it: the sidebar lists the folder again after.
    @Test(arguments: [false, true])
    func aFileGoneTakesItsLineOffTheDisk(isShown: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        let watch = isShown ? try shown(summaries, "A.md").1 : nil
        await summaries.settled()
        reader.remove("/w/A.md")
        summaries.filesGone(at: ["/w/A.md"])
        watch?.end()
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)

        // Found elsewhere, the same text takes its line along, without a run.
        reader.set("/w/B.md", text: "Excerpt.", model: "Body")
        await summaries.check(["/w/B.md"])
        #expect(model.runs == ["Body"])
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
    }

    @Test
    func aFileMarkneatMovesKeepsItsLineThoughItReadAsGone() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        summaries.filesGone(at: ["/w/A.md"])
        reader.move("/w/A.md", to: "/w/Archive/A.md", text: "Excerpt.")
        summaries.itemMoved(from: "/w/A.md", to: "/w/Archive/A.md")
        await summaries.settled()
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
    }

    /// Another app moved it out of the folder that's renamed.
    @Test
    func aFileGoneFromAFolderMarkneatMovesHasNoLineKept() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        reader.remove("/w/A.md")
        summaries.filesGone(at: ["/w/A.md"])
        summaries.itemMoved(from: "/w", to: "/w2")
        await summaries.settled()
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    /// The locked note may be the one moved from there, as nothing told.
    @Test(arguments: [false, true])
    func aLockTakesTheLinesOfFilesThatAreGone(isFound: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        reader.set("/w/B.md", text: "Excerpt.", model: "Other")
        let watches = try [shown(summaries, "A.md").1, shown(summaries, "B.md").1]
        await summaries.settled()
        watches.forEach { $0.end() }
        await summaries.flush()
        #expect(storedLines(in: folder).count == 2)
        reader.remove("/w/A.md")
        if isFound {
            summaries.notesFoundLocked(at: ["/w/Archive/A.md"])
        } else {
            summaries.noteLocked(at: "/w/Archive/A.md")
        }
        await summaries.goneCheck?.value
        await summaries.settled()
        await summaries.flush()
        #expect(Set(storedLines(in: folder).keys) == [SummaryStore.key(of: "/w/B.md")])
    }

    /// As on a server that's out of reach.
    @Test
    func aLookThatsStuckHoldsNoSaveUp() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let unstuck = DispatchSemaphore(value: 0)
        let looks = Atomic(0)
        let saved = Atomic(false)
        let summaries = makeSummaries(in: folder) { _ in
            looks.add(1, ordering: .relaxed)
            unstuck.wait()
            unstuck.signal()
            return true
        }
        reader.set("/w/B.md", text: "Excerpt.", model: "Other")
        let watches = try [shown(summaries, "A.md").1, shown(summaries, "B.md").1]
        await summaries.settled()
        reader.remove("/w/A.md")
        summaries.noteLocked(at: "/w/A.md")
        let saving = Task {
            await summaries.settled()
            await summaries.flush()
            saved.store(true, ordering: .relaxed)
        }
        // Never awaited while it may be stuck: `flush()` doesn't end when cancelled.
        for _ in 0..<500 where !saved.load(ordering: .relaxed) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(saved.load(ordering: .relaxed) && looks.load(ordering: .relaxed) == 1)
        #expect(Set(storedLines(in: folder).keys) == [SummaryStore.key(of: "/w/B.md")])
        unstuck.signal()
        await saving.value
        watches.forEach { $0.end() }
    }

    @Test
    func aFileThatComesBackHasItsLineKeptAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        summaries.filesGone(at: ["/w/A.md"])
        await summaries.check(["/w/A.md"])
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
        #expect(model.runs == ["Body"])
    }
}
