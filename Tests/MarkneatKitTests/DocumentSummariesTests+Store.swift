import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The model's lines across launches (`SummaryStore`).
extension DocumentSummariesTests {
    private func makeSummaries(in folder: TemporaryFolder, version: Int = 1, system: String = "27.2") -> DocumentSummaries {
        DocumentSummaries(
            clock: clock,
            summarizer: model,
            store: SummaryStore(url: storeURL(in: folder), version: version, system: system),
            reading: { [reader] path, known, _ in reader.read(path, known: known) }
        )
    }

    private func storedLines(in folder: TemporaryFolder) -> [String: SummaryStore.Kept] {
        SummaryStore(url: storeURL(in: folder), version: 1, system: "27.2").load()
    }

    private func storeURL(in folder: TemporaryFolder) -> URL {
        folder.url.appendingPathComponent("summaries.json")
    }

    /// Runs the model on A's text and keeps its line.
    private func keepLine(in folder: TemporaryFolder) async throws {
        reader.set("/w/A.md", text: "Excerpt.", model: "Body", tasks: TaskProgress(done: 1, total: 2))
        let summaries = makeSummaries(in: folder)
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))
        watch.end()
        await summaries.flush()
    }

    @Test
    func aModelLineOutlivesTheLaunch() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let stored = try String(contentsOf: storeURL(in: folder), encoding: .utf8)
        #expect(stored.contains("Line for Body"))
        #expect(!stored.contains("A.md"))

        let summaries = makeSummaries(in: folder)
        let (summary, watch) = try shown(summaries, "A.md")
        #expect(summary.state == .text("Line for Body"))
        #expect(summary.tasks == TaskProgress(done: 1, total: 2))
        await summaries.settled()
        #expect(model.runs == ["Body"])
        #expect(reader.contentReads == 1)
        watch.end()
    }

    /// Its count is read again, its line kept without a run.
    @Test
    func aLineKeptBeforeTasksWereCountedReadsItsFileAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let store = SummaryStore(url: storeURL(in: folder), version: 1, system: "27.2")
        store.save(store.load().mapValues { kept in
            var kept = kept
            kept.tasks = nil
            return kept
        })

        let summaries = makeSummaries(in: folder)
        let (summary, watch) = try shown(summaries, "A.md")
        #expect(summary.state == .text("Line for Body"))
        await summaries.settled()
        #expect(reader.contentReads == 2)
        #expect(model.runs == ["Body"])
        #expect(summary.state == .text("Line for Body"))
        #expect(summary.tasks == TaskProgress(done: 1, total: 2))
        watch.end()
    }

    @Test
    func aLineIsWrittenOnceTheSaveDelayPasses() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let summaries = makeSummaries(in: folder)
        let (_, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        watch.end()
        await clock.waitForSleepers(1)
        clock.advance(by: DocumentSummaries.saveDelay - .milliseconds(1))
        #expect(clock.pendingSleepers == 1)
        clock.advance(by: .milliseconds(1))
        for _ in 0..<1_000 where summaries.saveTask != nil {
            await Task.yield()
        }
        #expect(summaries.saveTask == nil)
        #expect(!summaries.needsSave)
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
    }

    @Test
    func aFileMovedBetweenLaunchesTakesItsLine() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        reader.move("/w/A.md", to: "/w/B.md", text: "Excerpt.")

        let summaries = makeSummaries(in: folder)
        let (summary, watch) = try shown(summaries, "B.md")
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))
        #expect(model.runs == ["Body"])
        watch.end()
    }

    /// The old line shows from the start, rather than a placeholder, until the new text's run ends.
    @Test
    func aLineWaitingOnARunAtQuitShowsNextLaunch() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        reader.set("/w/A.md", text: "Excerpt.", model: "Body 2")
        model.isHeld = true
        let first = makeSummaries(in: folder)
        let (_, firstWatch) = try shown(first, "A.md")
        await model.waitForRuns(2)
        await first.flush()
        firstWatch.end()
        model.release(.unavailable)

        let summaries = makeSummaries(in: folder)
        let (summary, watch) = try shown(summaries, "A.md")
        #expect(summary.state == .text("Line for Body"))
        await model.waitForRuns(3)
        #expect(summary.state == .text("Line for Body"))
        model.release(.summary("Line for Body 2"))
        await summaries.settled()
        #expect(summary.state == .text("Line for Body 2"))
        watch.end()
    }

    @Test
    func aNewSummarizerVersionDropsKeptLines() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder, version: 2)
        let (summary, watch) = try shown(summaries, "A.md")
        #expect(summary.state == .pending)
        await summaries.settled()
        #expect(model.runs == ["Body", "Body"])
        watch.end()
    }

    @Test
    func aRemovedFilesLineIsDropped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        summaries.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: [.removed])])
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    @Test
    func aTrashedFilesLineIsDropped() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        summaries.itemTrashed(at: "/w/A.md")
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)

        // Put back outside Markneat: the same file, its line as it was.
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))
        #expect(model.runs == ["Body"])
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
        watch.end()
    }

    @Test
    func aFolderPutBackKeepsItsLinesUnshown() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        _ = summaries.summary(for: node("A.md"))
        summaries.itemTrashed(at: "/w")
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
        summaries.itemPutBack(at: "/w")
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
    }

    /// A file presenter hears a trash as a deletion, not the rename FSEvents reports.
    @Test
    func aFolderPutBackAfterItsDeletionIsHeardKeepsItsLines() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        _ = summaries.summary(for: node("A.md"))
        summaries.itemTrashed(at: "/w")
        summaries.filesChanged([WorkspaceFileEvent(path: "/w", flags: [.removed, .isDirectory])])
        summaries.itemPutBack(at: "/w")
        await summaries.flush()
        #expect(storedLines(in: folder).count == 1)
    }

    /// Undo puts the folder back, the note trashed before it still in the Trash.
    @Test
    func aNoteTrashedBeforeItsFolderStaysOffDisk() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)

        let summaries = makeSummaries(in: folder)
        summaries.itemTrashed(at: "/w/A.md")
        summaries.itemTrashed(at: "/w")
        summaries.itemPutBack(at: "/w")
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    @Test
    func aMacOSUpdateRetriesDeclinedNotes() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        reader.set("/w/B.md", text: "Excerpt B.", model: "Body B")
        model.answer = .declined
        let first = makeSummaries(in: folder)
        let (_, firstWatch) = try shown(first, "B.md")
        await first.settled()
        firstWatch.end()
        await first.flush()
        model.answer = nil

        let unchanged = makeSummaries(in: folder)
        let (stillDeclined, unchangedWatch) = try shown(unchanged, "B.md")
        await unchanged.settled()
        #expect(stillDeclined.state == .text("Excerpt B."))
        #expect(model.runs == ["Body", "Body B"])
        unchangedWatch.end()

        let summaries = makeSummaries(in: folder, system: "27.3")
        let (kept, keptWatch) = try shown(summaries, "A.md")
        let (declined, declinedWatch) = try shown(summaries, "B.md")
        await summaries.settled()
        #expect(kept.state == .text("Line for Body"))
        #expect(declined.state == .text("Line for Body B"))
        #expect(model.runs == ["Body", "Body B", "Body B"])
        keptWatch.end()
        declinedWatch.end()
    }

    @Test
    func anUndecodableStoreIsDeleted() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("{", to: "summaries.json")
        #expect(storedLines(in: folder).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: storeURL(in: folder).path))
    }

    /// The line goes from the disk too: with the note locked while closed, as another device does, or while it's open.
    @Test(arguments: [false, true])
    func aLockedNotesLineIsForgotten(whileOpen: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        reader.setUnreadable("/w/A.md")
        if whileOpen {
            summaries.setLiveTasks(TaskProgress(done: 1, total: 2), for: "/w/A.md")
            summaries.noteLocked(at: "/w/A.md")
        }

        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .empty)
        #expect(summary.tasks == .none)
        // Soon, not only at quit.
        #expect(summaries.saveTask != nil)
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
        watch.end()
    }

    @Test
    func aLineItsNoteNoLongerNeedsLeavesTheDisk() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        reader.set("/w/A.md", text: "Short.")
        await summaries.check(["/w/A.md"])
        #expect(summaries.saveTask != nil)
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    @Test
    func aReadFromBeforeTheLockBringsNoLineBack() async throws {
        let reads = Mutex(0)
        let summaries = DocumentSummaries(clock: clock) { _, _, _ in
            let isFirst = reads.withLock { reads in
                reads += 1
                return reads == 1
            }
            let stamp = SummaryStamp(size: 0, modified: 0, modifiedNanoseconds: 0, inode: 1)
            let document = MarkdownParser.parse(SourceBuffer("Plain text."))
            return isFirst ? .read(stamp, SummaryInput(document: document, isCut: false, name: "A", budget: 0)) : .unreadable
        }
        let (summary, watch) = try shown(summaries, "A.md")
        summaries.noteLocked(at: "/w/A.md")
        await summaries.settled()
        #expect(reads.withLock(\.self) == 2)
        #expect(summary.state == .empty)
        watch.end()
    }

    @Test(arguments: [false, true])
    func aLockForgetsTheLineUnderTheNotesEarlierPath(sinceRelaunch: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        if !sinceRelaunch {
            // As a row that showed it before another app renamed it.
            _ = summaries.summary(for: node("A.md"))
        }
        reader.set("/w/B.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "B.md")
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))

        reader.setUnreadable("/w/B.md")
        summaries.noteLocked(at: "/w/B.md")
        await summaries.settled()
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
        watch.end()
    }

    @Test
    func aLineWhoseNextRunFailsLeavesTheDisk() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        reader.set("/w/A.md", text: "Excerpt.", model: "New body")
        model.answer = .unavailable
        let (_, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summaries.saveTask != nil)
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
        watch.end()
    }
}
