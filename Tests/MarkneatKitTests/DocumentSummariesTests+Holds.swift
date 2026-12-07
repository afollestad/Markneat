import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// When the model waits: with Markneat in the background, in Low Power Mode, and after a rate limit.
extension DocumentSummariesTests {
    @Test(arguments: [false, true])
    func aHeldModelShowsTheExcerptUntilReleased(lowPower: Bool) async throws {
        let summaries = makeSummaries()
        func hold(_ isOn: Bool) {
            if lowPower {
                summaries.setLowPowerMode(isOn)
            } else {
                summaries.setAppActive(!isOn)
            }
        }
        hold(true)
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Excerpt."))
        #expect(model.runs.isEmpty)

        hold(false)
        await summaries.settled()
        #expect(summary.state == .text("Line for Body"))
        watch.end()
    }

    /// A placeholder gives way to the excerpt as the hold begins; an old line stays, and its run waits for the release.
    @Test
    func aHoldKeepsOldLinesAndClearsPlaceholders() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Excerpt A.", model: "Old A")
        let (rowA, watchA) = try shown(summaries, "A.md")
        await summaries.settled()

        model.isHeld = true
        reader.set("/w/B.md", text: "Excerpt B.", model: "Body B")
        let (rowB, watchB) = try shown(summaries, "B.md")
        await model.waitForRuns(2)
        reader.set("/w/A.md", text: "Excerpt A.", model: "New A")
        watchA.end()
        let againA = summaries.beginWatching(rowA)
        // Read after A's, so A's has been queued once C shows.
        reader.set("/w/C.md", text: "Excerpt C.", model: "Body C")
        let (rowC, watchC) = try shown(summaries, "C.md")
        try await waitUntil { rowC.state == .loading }

        summaries.setAppActive(false)
        #expect(rowC.state == .text("Excerpt C."))
        #expect(rowA.state == .text("Line for Old A"))
        model.release(.summary("B."))
        await summaries.settled()
        #expect(rowB.state == .text("B."))
        #expect(model.runs.count == 2)

        model.isHeld = false
        summaries.setAppActive(true)
        await summaries.settled()
        #expect(rowA.state == .text("Line for New A"))
        #expect(rowC.state == .text("Line for Body C"))
        [againA, watchB, watchC].forEach { $0.end() }
    }

    /// A file changed behind a hold keeps its model line, and is run, not read again, once the hold ends.
    @Test
    func aFileChangedWhileHeldKeepsItsLine() async throws {
        let summaries = makeSummaries()
        reader.set("/w/A.md", text: "Excerpt.", model: "Old")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()

        summaries.setAppActive(false)
        reader.set("/w/A.md", text: "Excerpt.", model: "New")
        watch.end()
        let again = summaries.beginWatching(summary)
        await summaries.settled()
        #expect(summary.state == .text("Line for Old"))

        summaries.setAppActive(true)
        await summaries.settled()
        #expect(summary.state == .text("Line for New"))
        #expect(reader.contentReads == 2)
        again.end()
    }

    @Test
    func aHeldExcerptFollowsEdits() async throws {
        let summaries = makeSummaries()
        summaries.setLowPowerMode(true)
        reader.set("/w/A.md", text: "First.", model: "Body 1")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        var current = watch
        for (number, text) in ["Second.", "Third."].enumerated() {
            reader.set("/w/A.md", text: text, model: "Body \(number + 2)")
            current.end()
            current = summaries.beginWatching(summary)
            await summaries.settled()
            #expect(summary.state == .text(text))
        }
        current.end()
    }

    /// A rename changes the excerpt but not the model text; the new one shows, and still follows edits.
    @Test
    func aHeldExcerptFollowsARename() async throws {
        let summaries = makeSummaries()
        summaries.setLowPowerMode(true)
        reader.set("/w/A.md", text: "First.", model: "Body 1")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        reader.set("/w/A.md", text: "Second.", model: "Body 2")
        watch.end()
        let edited = summaries.beginWatching(summary)
        await summaries.settled()

        reader.move("/w/A.md", to: "/w/B.md", text: "Renamed.")
        edited.end()
        summaries.itemMoved(from: "/w/A.md", to: "/w/B.md")
        let (renamed, renamedWatch) = try shown(summaries, "B.md")
        await summaries.settled()
        #expect(renamed.state == .text("Renamed."))
        reader.set("/w/B.md", text: "Third.", model: "Body 3")
        renamedWatch.end()
        let again = summaries.beginWatching(renamed)
        await summaries.settled()
        #expect(renamed.state == .text("Third."))
        again.end()
    }

    /// A wait the model gives replaces the doubling, and an answer starts it over.
    @Test
    func aRateLimitBacksOff() async throws {
        let summaries = makeSummaries()
        model.answer = .rateLimited(retryAfter: nil)
        reader.set("/w/A.md", text: "Excerpt.", model: "Body")
        let (summary, watch) = try shown(summaries, "A.md")
        await summaries.settled()
        #expect(summary.state == .text("Excerpt."))

        for (runs, wait) in [(1, 30), (2, 60)] {
            try await expectRun(runs + 1, after: .seconds(wait), in: summaries)
        }
        model.answer = .rateLimited(retryAfter: .seconds(5))
        try await expectRun(4, after: .seconds(120), in: summaries)
        // A reset date already past counts as none.
        model.answer = .rateLimited(retryAfter: .seconds(-5))
        try await expectRun(5, after: .seconds(5), in: summaries)
        model.answer = nil
        try await expectRun(6, after: .seconds(480), in: summaries)
        #expect(summary.state == .text("Line for Body"))

        model.answer = .rateLimited(retryAfter: nil)
        reader.set("/w/A.md", text: "Excerpt.", model: "New")
        watch.end()
        let again = summaries.beginWatching(summary)
        await model.waitForRuns(7)
        await summaries.settled()
        model.answer = nil
        try await expectRun(8, after: .seconds(30), in: summaries)
        #expect(summary.state == .text("Line for New"))
        again.end()
    }

    /// Run `count` starts only once the wait after the run before has passed in full.
    private func expectRun(_ count: Int, after wait: Duration, in summaries: DocumentSummaries) async throws {
        await clock.waitForSleepers(1)
        clock.advance(by: wait - .seconds(1))
        #expect(clock.pendingSleepers == 1)
        #expect(model.runs.count == count - 1)
        clock.advance(by: .seconds(1))
        await model.waitForRuns(count)
        await summaries.settled()
    }
}
