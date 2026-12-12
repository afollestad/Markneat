import Foundation
import MarkneatTestSupport
import Testing

/// What keeps the test process running when something stops the main run loop under a hosted view.
extension EditorWindowTests {
    /// The main run loop stopped while a test waits, as AppKit stops it when it posts an event, and the process goes
    /// on, the stop reported with the test's name: twice over, since a run loop kept through its first stop alone would
    /// pass once.
    @Test
    func theMainRunLoopStoppedUnderATestIsReportedAndTheProcessGoesOn() async throws {
        // Without the run loop kept running, the stop below would end the process, and every test still to run with it.
        try #require(MainRunLoop.isKeptRunning)
        let name = try #require(Test.current?.name)
        var reports: [String] = []
        let report = MainRunLoop.report
        MainRunLoop.report = { reports.append($0) }
        defer { MainRunLoop.report = report }
        for stop in 1...2 {
            CFRunLoopStop(CFRunLoopGetMain())
            await Self.runLoopGoesRound()
            // At least: a stop of AppKit's own could come in the same moments.
            #expect(reports.count >= stop)
            let last = try #require(reports.last)
            #expect(last.contains(name))
        }
    }

    /// `scripts/desktop/test.sh` lists the stops by the prefix they're logged with, the one trace a passing run has of
    /// them.
    @Test
    func theTestScriptListsStopsByTheirLogPrefix() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: repo.appendingPathComponent("scripts/desktop/test.sh"), encoding: .utf8)
        #expect(script.contains("match($0, /\(MainRunLoop.logPrefix)/)"))
    }

    /// Waits for a block of the run loop's own, which it runs after serving the main queue, where the test stopped it.
    /// The run loop takes a stop at the end of the turn it came in, so the test goes on in a later turn, the stop
    /// reported.
    private static func runLoopGoesRound() async {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform {
                continuation.resume()
            }
        }
    }
}
