import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// When the sidebar's summaries read files, and what a row shows meanwhile.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct DocumentSummariesTests {
    let clock = ManualClock()
    let reader = FakeSummaryReader()
    let model = FakeSummarizer()

    func makeSummaries() -> DocumentSummaries {
        DocumentSummaries(clock: clock, summarizer: model, isThere: reader.isThere) { [reader] path, known, _ in
            reader.read(path, known: known)
        }
    }

    func node(_ name: String, kind: FileTreeNode.Kind = .markdown) -> FileTreeNode {
        node(real: "/w/\(name)", kind: kind)
    }

    private func node(real: String, kind: FileTreeNode.Kind = .markdown) -> FileTreeNode {
        FileTreeNode(
            url: URL(fileURLWithPath: real),
            relativePath: URL(fileURLWithPath: real).lastPathComponent,
            kind: kind,
            isSymbolicLink: false,
            isCycle: false,
            realPath: real
        )
    }

    @Test
    func aRowHoldsItsLineUntilTheFileIsRead() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        #expect(summaries.summary(for: node("A.md", kind: .other)) == nil)
        let summary = try #require(summaries.summary(for: node("A.md")))
        #expect(summary.state == .pending)

        let watch = summaries.beginWatching(summary)
        await summaries.settled()
        #expect(summary.state == .text("Hello."))
        #expect(summaries.summary(for: node("A.md")) === summary)
        watch.end()
    }

    @Test
    func aRowChecksAFileAnotherWatchHolds() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        let summary = try #require(summaries.summary(for: node("A.md")))
        let held = summaries.beginWatching(summary)
        await summaries.settled()

        reader.set("/w/A.md", text: "Goodbye.")
        let row = summaries.beginWatching(summary)
        await summaries.settled()

        #expect(summary.state == .text("Goodbye."))
        row.end()
        held.end()
    }

    @Test
    func aKeptSummaryShowsAtOnceAndIsCheckedOnlyByStamp() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        var summary = summaries.summary(for: node("A.md"))
        summaries.beginWatching(try #require(summary)).end()
        await summaries.settled()
        summary = nil

        let again = try #require(summaries.summary(for: node("A.md")))
        #expect(again.state == .text("Hello."))
        let watch = summaries.beginWatching(again)
        await summaries.settled()
        #expect(reader.reads == ["/w/A.md", "/w/A.md"])
        #expect(reader.contentReads == 1)
        watch.end()
    }

    /// Rows scrolled past before their turn are never read; of the rest, the file shown last goes first.
    @Test
    func onlyShownFilesAreReadNewestFirst() async throws {
        let summaries = makeSummaries()
        let paths = ["A.md", "B.md", "C.md", "D.md"]
        let rows = try paths.map { try #require(summaries.summary(for: node($0))) }
        // A's read starts at once; the rest wait behind it.
        let watches = rows.map { summaries.beginWatching($0) }
        watches[1].end()
        await summaries.settled()
        #expect(reader.reads == ["/w/A.md", "/w/D.md", "/w/C.md"])
        #expect(rows[1].state == .pending)
        watches.forEach { $0.end() }
    }

    /// A file with no line yet goes before one shown again, whose kept line is already there.
    @Test
    func unreadFilesAreReadFirst() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        let kept = try #require(summaries.summary(for: node("A.md")))
        summaries.beginWatching(kept).end()
        await summaries.settled()

        let rows = try ["X.md", "B.md", "A.md"].map { try #require(summaries.summary(for: node($0))) }
        // X's read starts at once; B and A wait behind it, A asked for last.
        let watches = rows.map { summaries.beginWatching($0) }
        await summaries.settled()
        #expect(reader.reads == ["/w/A.md", "/w/X.md", "/w/B.md", "/w/A.md"])
        watches.forEach { $0.end() }
    }

    /// Changes restart the wait, so a file being typed into is read once, after it goes quiet.
    @Test
    func aChangedFileIsReadOnceItGoesQuiet() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Old.")
        let summary = try #require(summaries.summary(for: node("A.md")))
        let watch = summaries.beginWatching(summary)
        await summaries.settled()

        reader.set("/w/A.md", text: "New.")
        summaries.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: [.modified])])
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(9))
        // The first wait ends as the second starts, which hasn't begun its own yet.
        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: "/w/A.md", flags: [.modified])]) == 0)
        #expect(clock.pendingSleepers == 0)
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(9))
        #expect(clock.pendingSleepers == 1)
        clock.advance(by: .seconds(1))
        try await waitUntil { summary.state == .text("New.") }
        #expect(reader.contentReads == 2)
        watch.end()
    }

    @Test
    func aFileGoneUnderAMovedFolderLosesItsSummary() async throws {
        let summaries = makeSummaries()
        reader.set("/w/Trips/A.md", text: "Hello.")
        let summary = try #require(summaries.summary(for: node("Trips/A.md")))
        let watch = summaries.beginWatching(summary)
        await summaries.settled()

        reader.remove("/w/Trips/A.md")
        summaries.filesChanged([WorkspaceFileEvent(path: "/w/Trips", flags: [.renamed, .isDirectory])])
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(10))
        try await waitUntil { summary.state == .empty }
        watch.end()
    }

    /// An event for a file's folder reaches it, its path written with a trailing slash or the volume's root; a rescan
    /// reaches every shown file, wherever it points.
    @Test(arguments: [("/w/", WorkspaceFileEvent.Flags.modified), ("/", .modified), ("/elsewhere", .mustRescan)])
    func aFolderOrRescanChecksItsShownFiles(path: String, flags: WorkspaceFileEvent.Flags) async throws {
        let summaries = makeSummaries()
        let summary = try #require(summaries.summary(for: node("A.md")))
        let watch = summaries.beginWatching(summary)
        await summaries.settled()

        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: "/elsewhere", flags: .modified)]) == 0)
        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: path, flags: flags)]) == 1)
        watch.end()
    }

    /// Past the limit, the file shown longest ago goes, never one a row shows.
    @Test
    func theLeastRecentlyShownFilesAreForgottenFirst() async throws {
        let summaries = makeSummaries()
        let names = (0...DocumentSummaries.capacity).map { "\($0).md" }
        for name in names {
            reader.set("/w/\(name)", text: "Hello.")
        }
        let shown = try #require(summaries.summary(for: node(names[0])))
        let watch = summaries.beginWatching(shown)
        func read(_ name: String) async throws {
            let watch = summaries.beginWatching(try #require(summaries.summary(for: node(name))))
            await summaries.settled()
            watch.end()
        }
        for name in names.dropFirst().dropLast() {
            try await read(name)
        }
        // Shown again, so the file after it is now the one shown longest ago.
        _ = summaries.summary(for: node(names[1]))
        try await read(names[names.count - 1])

        #expect(shown.state == .text("Hello."))
        #expect(summaries.summary(for: node(names[1]))?.state == .text("Hello."))
        #expect(summaries.summary(for: node(names[2]))?.state == .pending)
        watch.end()
    }

    /// A file Markneat makes starts one line, and a folder it renames carries its files' summaries to its new path.
    @Test
    func markneatsOwnFilesKeepTheirLines() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let summaries = makeSummaries()
        let made = try folder.write("", to: "Untitled.md")
        summaries.fileCreated(at: made)
        #expect(summaries.summary(for: node(real: FileTreeLister.realPath(of: made)))?.state == .empty)

        let real = FileTreeLister.realPath(of: folder.url)
        reader.set("\(real)/Trips/A.md", text: "Hello.")
        reader.set("\(real)/Trips 2/A.md", text: "Beside it.")
        let beside = try #require(summaries.summary(for: node(real: "\(real)/Trips 2/A.md")))
        summaries.beginWatching(beside).end()
        await summaries.settled()
        let old = try #require(summaries.summary(for: node(real: "\(real)/Trips/A.md")))
        summaries.beginWatching(old).end()
        await summaries.settled()
        summaries.itemMoved(from: "\(real)/Trips", to: "\(real)/Travel")
        // FSEvents flags both ends of the move as renamed, which may come before the row asks.
        summaries.filesChanged(["Trips", "Travel"].map { WorkspaceFileEvent(path: "\(real)/\($0)", flags: [.renamed, .isDirectory]) })
        #expect(summaries.summary(for: node(real: "\(real)/Travel/A.md"))?.state == .text("Hello."))
        #expect(summaries.summary(for: node(real: "\(real)/Trips 2/A.md"))?.state == .text("Beside it."))
    }

    /// A renamed file shows the line it had until the read.
    @Test
    func aRenamedFileIsReadAgain() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Groceries")
        let summary = try #require(summaries.summary(for: node("A.md")))
        summaries.beginWatching(summary).end()
        await summaries.settled()

        reader.move("/w/A.md", to: "/w/Groceries.md", text: "Milk.")
        summaries.itemMoved(from: "/w/A.md", to: "/w/Groceries.md")
        let renamed = try #require(summaries.summary(for: node("Groceries.md")))
        #expect(renamed.state == .text("Groceries"))
        let watch = summaries.beginWatching(renamed)
        await summaries.settled()
        #expect(renamed.state == .text("Milk."))
        watch.end()
    }

    /// A row drawn at a moved file's new path before its summary was carried there takes it from the check, which a
    /// move that keeps the name never reads past.
    @Test
    func aRowDrawnBeforeTheMoveTakesTheCarriedLine() async throws {
        let summaries = makeSummaries()
        reader.set("/w/Trips/A.md", text: "Hello.")
        let old = try #require(summaries.summary(for: node(real: "/w/Trips/A.md")))
        summaries.beginWatching(old).end()
        await summaries.settled()

        reader.move("/w/Trips/A.md", to: "/w/Travel/A.md", text: "Hello.")
        let row = try #require(summaries.summary(for: node(real: "/w/Travel/A.md")))
        summaries.itemMoved(from: "/w/Trips/A.md", to: "/w/Travel/A.md")
        let watch = summaries.beginWatching(row)
        await summaries.settled()
        #expect(row.state == .text("Hello."))
        #expect(reader.contentReads == 1)
        watch.end()
    }

    /// A file no row shows is forgotten once it goes, and read afresh if a file appears in its place.
    @Test
    func anUnshownFileThatGoesIsForgotten() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        var summary = summaries.summary(for: node("A.md"))
        summaries.beginWatching(try #require(summary)).end()
        await summaries.settled()
        summary = nil

        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: "/w/A.md", flags: [.removed])]) == 0)
        #expect(summaries.summary(for: node("A.md"))?.state == .pending)
    }

    @Test
    func aSummaryIsWatchedUntilItsLastRowGoes() async throws {
        let summaries = makeSummaries()
        let summary = try #require(summaries.summary(for: node("A.md")))
        let first = summaries.beginWatching(summary)
        let second = summaries.beginWatching(summary)
        await summaries.settled()

        first.end()
        first.end()
        summaries.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: [.modified])])
        await clock.waitForSleepers(1)
        second.end()
        #expect(clock.pendingSleepers == 0)
        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: "/w/A.md", flags: [.modified])]) == 0)
    }

    @Test
    func aWatchingTaskStopsWhenCancelled() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Hello.")
        let summary = try #require(summaries.summary(for: node("A.md")))
        let task = Task { await summaries.watch(summary) }
        try await waitUntil { summary.state == .text("Hello.") }
        task.cancel()
        await task.value
        #expect(checksScheduled(summaries, [WorkspaceFileEvent(path: "/w/A.md", flags: [.modified])]) == 0)
    }

    /// An evicted or non-text file shows one line at once when shown again, and is checked afresh each time.
    @Test
    func anUnreadableFileStaysOneLineAndIsCheckedAgain() async throws {
        let summaries = makeSummaries()
        reader.setUnreadable("/w/A.md")
        var summary = summaries.summary(for: node("A.md"))
        summaries.beginWatching(try #require(summary)).end()
        await summaries.settled()
        summary = nil

        reader.set("/w/A.md", text: "Downloaded.")
        let again = try #require(summaries.summary(for: node("A.md")))
        #expect(again.state == .empty)
        let watch = summaries.beginWatching(again)
        await summaries.settled()
        #expect(again.state == .text("Downloaded."))
        watch.end()
    }

    /// Quiet-period checks `events` started, less those they replaced.
    private func checksScheduled(_ summaries: DocumentSummaries, _ events: [WorkspaceFileEvent]) -> Int {
        let before = summaries.pendingChecks
        summaries.filesChanged(events)
        return summaries.pendingChecks - before
    }
}

/// Files by path, each with a stamp that changes whenever its text is set.
final class FakeSummaryReader: Sendable {
    private struct File {
        let stamp: SummaryStamp
        let text: String?
        let model: String?
        var tasks = TaskProgress.none
    }

    private struct State {
        var files: [String: File] = [:]
        var unreadable: Set<String> = []
        var reads: [String] = []
        var contentReads = 0
        var nextInode: UInt64 = 1
    }

    private let state = Mutex(State())

    var reads: [String] {
        state.withLock { $0.reads }
    }

    /// Reads past an unchanged stamp.
    var contentReads: Int {
        state.withLock { $0.contentReads }
    }

    /// `model` is the file's model text.
    func set(_ path: String, text: String?, model: String? = nil, tasks: TaskProgress = .none) {
        state.withLock { state in
            state.nextInode += 1
            state.files[path] = File(
                stamp: SummaryStamp(size: 0, modified: 0, modifiedNanoseconds: 0, inode: state.nextInode), text: text, model: model, tasks: tasks
            )
            state.unreadable.remove(path)
        }
    }

    func setUnreadable(_ path: String) {
        state.withLock { state in
            state.files[path] = nil
            state.unreadable.insert(path)
        }
    }

    /// Moves a file, keeping its stamp, as a rename does; `text` is what it reads as under its new name.
    func move(_ path: String, to destination: String, text: String?) {
        state.withLock { state in
            guard let file = state.files.removeValue(forKey: path) else {
                return
            }
            state.files[destination] = File(stamp: file.stamp, text: text, model: file.model, tasks: file.tasks)
        }
    }

    @Sendable
    func isThere(_ path: String) -> Bool {
        state.withLock { $0.files[path] != nil || $0.unreadable.contains(path) }
    }

    func remove(_ path: String) {
        state.withLock { $0.files[path] = nil }
    }

    func read(_ path: String, known: SummaryStamp?) -> SummaryRead {
        state.withLock { state in
            state.reads.append(path)
            if state.unreadable.contains(path) {
                return .unreadable
            }
            guard let file = state.files[path] else {
                return .gone
            }
            if file.stamp == known {
                return .unchanged
            }
            state.contentReads += 1
            return .read(file.stamp, SummaryInput(excerpt: file.text, modelText: file.model, tasks: file.tasks))
        }
    }
}
