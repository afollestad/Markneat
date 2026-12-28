import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The model's lines across launches (`SummaryStore`).
extension DocumentSummariesTests {
    func makeSummaries(
        in folder: TemporaryFolder, version: Int = 1, system: String = "27.2", isThere: (@Sendable (String) -> Bool)? = nil
    ) -> DocumentSummaries {
        DocumentSummaries(
            clock: clock,
            summarizer: model,
            store: SummaryStore(url: storeURL(in: folder), version: version, system: system),
            isThere: isThere ?? reader.isThere,
            reading: { [reader] path, known, _ in reader.read(path, known: known) }
        )
    }

    func storedLines(in folder: TemporaryFolder) -> [String: SummaryStore.Kept] {
        SummaryStore(url: storeURL(in: folder), version: 1, system: "27.2").load()
    }

    private func storeURL(in folder: TemporaryFolder) -> URL {
        folder.url.appendingPathComponent("summaries.json")
    }

    /// Runs the model on A's text and keeps its line.
    func keepLine(in folder: TemporaryFolder) async throws {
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
        try await waitUntil { summaries.saveTask == nil }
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

    /// The read finds the text as it was, and lands once the note is locked.
    @Test
    func aReadUnderWayAsAFileMovesAndLocksKeepsNothing() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Secret.")
        let (_, watch) = try shown(summaries, "A.md")
        #expect(summaries.reading == "/w/A.md")
        summaries.fileMoved(from: "/w/A.md", to: "/w/B.md")
        summaries.notesFoundLocked(at: ["/w/B.md"])
        reader.remove("/w/A.md")
        reader.setUnreadable("/w/B.md")
        await summaries.settled()
        #expect(!summaries.entries.values.contains { $0.excerpt != nil })
        watch.end()
    }

    /// Another file was there before, as one since moved to the Trash.
    @Test
    func aMovedFilesLineTakesTheOneKeptAtItsNewPath() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        reader.set("/w/B.md", text: "Older.")
        await summaries.check(["/w/B.md"])
        reader.move("/w/A.md", to: "/w/B.md", text: "Excerpt.")
        summaries.fileMoved(from: "/w/A.md", to: "/w/B.md")
        #expect(summaries.entries["/w/B.md"]?.summary == "Line for Body")
        #expect(summaries.entries["/w/A.md"] == nil)
    }

    @Test
    func aLineGoesWithAFileSyncMovedAndThenWithItsLock() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder)
        reader.move("/w/A.md", to: "/w/B.md", text: "Excerpt.")
        summaries.fileMoved(from: "/w/A.md", to: "/w/B.md")
        #expect(summaries.entries["/w/B.md"]?.summary == "Line for Body")

        reader.setUnreadable("/w/B.md")
        summaries.notesFoundLocked(at: ["/w/B.md"])
        await summaries.settled()
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    /// Renamed elsewhere, with another made at its place.
    @Test
    func aMovedFilesRowKeepsNothingOfItForTheFileThereNow() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Secret.")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Secret."))
        reader.set("/w/A.md", text: "Groceries.")
        summaries.fileMoved(from: "/w/A.md", to: "/w/B.md")
        #expect(summary.state != .text("Secret."))
        await summaries.settled()
        #expect(summary.state == .text("Groceries."))
        watch.end()
    }

    /// Whose lines aren't taken.
    @Test
    func aLockLeavesNoLineAnotherVersionKeptOnDisk() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try await keepLine(in: folder)
        let summaries = makeSummaries(in: folder, version: 2)
        summaries.noteLockedElsewhere(at: "/w/A.md")
        await summaries.flush()
        #expect(storedLines(in: folder).isEmpty)
    }

    /// Its old name still opens it. Edited since, its line is told by its path alone. `queued`: its row's read waits as it's
    /// renamed.
    @Test(arguments: [false, true])
    func aNoteRenamedOnlyInCaseLeavesNoLineOnceLocked(queued: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let root = FileTreeLister.realPath(of: folder.url)
        let (old, new) = (root + "/diary.md", root + "/Diary.md")
        try folder.write(String(repeating: "Some words of it. ", count: 40), to: "diary.md")
        let summaries = DocumentSummaries(
            clock: clock, summarizer: model, store: SummaryStore(url: storeURL(in: folder), version: 1, system: "27.2"), reading: SummaryReader.read
        )
        // Read first, it ends only once the main actor is free.
        let other = summaries.beginWatching(summaries.summary(forFileAt: root + "/Other.md"))
        var watch = summaries.beginWatching(summaries.summary(forFileAt: old))
        if !queued {
            await summaries.settled()
        }
        try #require(summaries.requests == (queued ? [old] : []))
        try FileManager.default.moveItem(atPath: old, toPath: new)
        summaries.fileMoved(from: old, to: new)
        await summaries.settled()
        watch.end()
        watch = summaries.beginWatching(summaries.summary(forFileAt: new))
        await summaries.settled()
        try folder.write(String(repeating: "Other words of it. ", count: 40), to: "Diary.md")
        await summaries.check([new])
        await summaries.settled()
        await summaries.flush()
        #expect(storedLines(in: folder).values.contains { $0.line != nil })

        try LockedNoteEnvelope.seal(Data("x".utf8), with: .unstretched(salt: 1)).write(to: URL(fileURLWithPath: new))
        summaries.noteLockedElsewhere(at: new)
        await summaries.settled()
        await summaries.flush()
        watch.end()
        other.end()
        #expect(storedLines(in: folder).values.allSatisfy { $0.line == nil })
    }
}
