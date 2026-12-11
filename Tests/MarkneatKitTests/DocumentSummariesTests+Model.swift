import Foundation
import Observation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// When the sidebar's summaries run the model, and what a row shows meanwhile.
extension DocumentSummariesTests {
    func shown(_ summaries: DocumentSummaries, _ name: String) throws -> (FileSummary, SummaryWatch) {
        let summary = try #require(summaries.summary(for: node(name)))
        return (summary, summaries.beginWatching(summary))
    }

    @Test
    func aRowShowsAPlaceholderUntilTheModelsLine() async throws {
        let summaries = makeSummaries()
        model.isHeld = true
        reader.set("/w/A.md", text: "Excerpt.", model: "Body A")
        let (summary, watch) = try shown(summaries, "A.md")
        await model.waitForRuns(1)
        #expect(summary.state == .loading)

        model.release(.summary("About A."))
        await summaries.settled()
        #expect(summary.state == .text("About A."))
        watch.end()
    }

    /// A copy, or a change that leaves the model text as it was, takes the line without a run.
    @Test
    func aKnownModelTextRunsNoModel() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        reader.set("/w/B.md", text: "Other excerpt.", model: "Body")
        let (first, watchA) = try shown(summaries, "A.md")
        await summaries.settled()
        let (second, watchB) = try shown(summaries, "B.md")
        await summaries.settled()
        #expect(first.state == .text("Line for Body"))
        #expect(second.state == .text("Line for Body"))

        reader.set("/w/A.md", text: "Changed excerpt.", model: "Body")
        watchA.end()
        let again = summaries.beginWatching(first)
        await summaries.settled()
        #expect(reader.contentReads == 3)
        #expect(first.state == .text("Line for Body"))
        #expect(model.runs == ["Body"])
        again.end()
        watchB.end()
    }

    /// While the model rewrites a changed file's line, the old one stays.
    @Test
    func aChangedFileKeepsItsLineUntilTheNewOne() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Excerpt.", model: "Old")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()

        model.isHeld = true
        reader.set("/w/A.md", text: "Excerpt.", model: "New")
        watch.end()
        let again = summaries.beginWatching(summary)
        await model.waitForRuns(2)
        #expect(summary.state == .text("Line for Old"))
        model.release(.summary("Line for New"))
        await summaries.settled()
        #expect(summary.state == .text("Line for New"))
        again.end()
    }

    @Test
    func aDeclinedTextShowsItsExcerptForGood() async throws {
        let summaries = makeSummaries()
        model.answer = .declined
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Excerpt."))
        watch.end()

        summaries.beginWatching(summary).end()
        await summaries.settled()
        #expect(model.runs.count == 1)
        #expect(reader.contentReads == 1)
    }

    /// A row showing its excerpt keeps it while the model reads the file's new text.
    @Test
    func aRowShowingItsExcerptKeepsItWhileTheModelRuns() async throws {
        let summaries = makeSummaries()
        model.answer = .declined
        reader.set("/w/A.md", text: "Excerpt.", model: "Old")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()

        model.answer = nil
        model.isHeld = true
        reader.set("/w/A.md", text: "New excerpt.", model: "New")
        watch.end()
        let again = summaries.beginWatching(summary)
        await model.waitForRuns(2)
        #expect(summary.state == .text("New excerpt."))
        model.release(.summary("Line for New"))
        await summaries.settled()
        #expect(summary.state == .text("Line for New"))
        again.end()
    }

    /// With the model off, a row shows its excerpt at once, and the model runs once the row shows with it back on.
    @Test
    func anUnavailableModelIsTriedAgainOnceItsBack() async throws {
        let summaries = makeSummaries()
        model.isOn = false
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Excerpt."))
        #expect(model.runs.isEmpty)
        watch.end()

        model.isOn = true
        let again = summaries.beginWatching(summary)
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))
        again.end()
    }

    /// Of queued runs, the newest goes first; one no row shows any more is dropped, and shows its excerpt.
    @Test
    func theQueueRunsTheNewestAndDropsUnshownRows() async throws {
        let summaries = makeSummaries()
        model.isHeld = true
        for name in ["A", "B", "C", "D"] {
            reader.set("/w/\(name).md", text: "Excerpt \(name).", model: "Body \(name)")
        }
        let (_, watchA) = try shown(summaries, "A.md")
        await model.waitForRuns(1)
        let (rowB, watchB) = try shown(summaries, "B.md")
        let (rowC, watchC) = try shown(summaries, "C.md")
        let (rowD, watchD) = try shown(summaries, "D.md")
        try await waitUntil { [rowB, rowC, rowD].allSatisfy { $0.state == .loading } }
        watchC.end()

        model.release(.summary("A."))
        await model.waitForRuns(2)
        model.release(.summary("D."))
        await model.waitForRuns(3)
        model.release(.summary("B."))
        await summaries.settled()
        #expect(model.runs == ["Body A", "Body D", "Body B"])
        #expect(rowB.state == .text("B."))
        #expect(rowC.state == .text("Excerpt C."))
        [watchA, watchB, watchD].forEach { $0.end() }
    }

    /// A row with nothing on show goes ahead of a newer one still showing its old line.
    @Test
    func aRowWithNothingOnShowRunsFirst() async throws {
        let summaries = makeSummaries()
        reader.set("/w/E.md", text: "Excerpt E.", model: "Body E")
        let (rowE, watchE) = try shown(summaries, "E.md")
        await summaries.settled()

        model.isHeld = true
        reader.set("/w/A.md", text: "Excerpt A.", model: "Body A")
        reader.set("/w/B.md", text: "Excerpt B.", model: "Body B")
        reader.set("/w/F.md", text: "Excerpt F.")
        let (_, watchA) = try shown(summaries, "A.md")
        await model.waitForRuns(2)
        let (rowB, watchB) = try shown(summaries, "B.md")
        try await waitUntil { rowB.state == .loading }
        reader.set("/w/E.md", text: "Excerpt E.", model: "New E")
        watchE.end()
        let againE = summaries.beginWatching(rowE)
        // Read after E's, so E's has been queued once F shows.
        let (rowF, watchF) = try shown(summaries, "F.md")
        try await waitUntil { rowF.state == .text("Excerpt F.") }

        model.release(.summary("A."))
        await model.waitForRuns(3)
        #expect(model.runs.last == "Body B")
        model.release(.summary("B."))
        await model.waitForRuns(4)
        model.release(.summary("E."))
        await summaries.settled()
        #expect(rowE.state == .text("E."))
        [watchA, watchB, againE, watchF].forEach { $0.end() }
    }

    /// A run that never answers gives way after the timeout, and its row shows its excerpt.
    @Test
    func aStuckRunTimesOut() async throws {
        let summaries = makeSummaries()
        model.isHeld = true
        model.ignoresCancellation = true
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "A.md")
        await model.waitForRuns(1)
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(30))
        await summaries.settled()
        #expect(summary.state == .text("Excerpt."))
        watch.end()
        model.release(.summary("Late."))
    }

    @Test(arguments: [false, true])
    func waitingForRunsAndForQuietEndsWhenCancelled(whileWaiting: Bool) async throws {
        let summaries = makeSummaries()
        model.isHeld = true
        reader.set("/w/A.md", text: "Excerpt.", model: "Body A")
        let (_, watch) = try shown(summaries, "A.md")
        await model.waitForRuns(1)
        let ended = EndedWaits()
        let waits = [
            Task { await summaries.settled(); ended.count += 1 },
            Task { await self.model.waitForRuns(2); ended.count += 1 }
        ]
        if whileWaiting {
            // The quiet wait, made first, waits by the time the runs' does. The count isn't observable.
            for _ in 0..<1_000 where model.runWaiterCount == 0 {
                await Task.yield()
            }
            try #require(model.runWaiterCount == 1)
        }
        waits.forEach { $0.cancel() }
        try await waitUntil { ended.count == 2 }
        watch.end()
        model.release(.summary("Late."))
    }
}

@MainActor
@Observable
private final class EndedWaits {
    var count = 0
}

/// A model answering "Line for <text>", or held until `release(_:)`.
final class FakeSummarizer: DocumentSummarizer {
    private struct RunWaiter {
        let id: Int
        let count: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var isOn = true
        var isHeld = false
        var ignoresCancellation = false
        var answer: SummaryOutcome?
        var runs: [String] = []
        var held: [CheckedContinuation<SummaryOutcome, Never>] = []
        var runWaiters: [RunWaiter] = []
        var nextRunWaiter = 0
        var cancelledRunWaiters: Set<Int> = []
    }

    private let state = Mutex(State())

    var inputLimit: Int {
        1_000
    }

    var isAvailable: Bool {
        isOn
    }

    var version: Int {
        1
    }

    var isOn: Bool {
        get { state.withLock { $0.isOn } }
        set { state.withLock { $0.isOn = newValue } }
    }

    var isHeld: Bool {
        get { state.withLock { $0.isHeld } }
        set { state.withLock { $0.isHeld = newValue } }
    }

    var ignoresCancellation: Bool {
        get { state.withLock { $0.ignoresCancellation } }
        set { state.withLock { $0.ignoresCancellation = newValue } }
    }

    /// Every answer, in place of "Line for <text>".
    var answer: SummaryOutcome? {
        get { state.withLock { $0.answer } }
        set { state.withLock { $0.answer = newValue } }
    }

    var runs: [String] {
        state.withLock { $0.runs }
    }

    var runWaiterCount: Int {
        state.withLock { $0.runWaiters.count }
    }

    func summarize(_ text: String) async -> SummaryOutcome {
        let (isHeld, answer, woken) = state.withLock { state in
            state.runs.append(text)
            let count = state.runs.count
            let woken = state.runWaiters.filter { $0.count <= count }.map(\.continuation)
            state.runWaiters.removeAll { $0.count <= count }
            return (state.isHeld, state.answer, woken)
        }
        woken.forEach { $0.resume() }
        guard isHeld else {
            return answer ?? .summary("Line for \(text)")
        }
        return await withCheckedContinuation { continuation in
            state.withLock { $0.held.append(continuation) }
        }
    }

    /// Returns once `count` runs have started, or once the task is cancelled, as by a test's time limit.
    func waitForRuns(_ count: Int) async {
        let id = state.withLock { state in
            defer { state.nextRunWaiter += 1 }
            return state.nextRunWaiter
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let isDone = state.withLock { state in
                    guard state.cancelledRunWaiters.remove(id) == nil, state.runs.count < count else {
                        return true
                    }
                    state.runWaiters.append(RunWaiter(id: id, count: count, continuation: continuation))
                    return false
                }
                if isDone {
                    continuation.resume()
                }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                guard let index = state.runWaiters.firstIndex(where: { $0.id == id }) else {
                    // Not waiting yet, it sees this as it would wait, and doesn't.
                    state.cancelledRunWaiters.insert(id)
                    return nil
                }
                return state.runWaiters.remove(at: index).continuation
            }
            waiter?.resume()
        }
    }

    /// Answers the oldest held run.
    func release(_ outcome: SummaryOutcome) {
        let continuation = state.withLock { $0.held.isEmpty ? nil : $0.held.removeFirst() }
        continuation?.resume(returning: outcome)
    }
}
