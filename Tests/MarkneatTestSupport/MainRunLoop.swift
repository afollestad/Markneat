import Foundation

/// A test process's main run loop, kept running when something stops it.
///
/// Swift runs the process's main thread in `CFRunLoopRun()` and exits, with status 0, once that returns, as it does
/// when the run loop is stopped. AppKit stops it each time it posts an event (`-[NSEvent _postAtStart:]`), and has
/// many places of its own that post one. Such an event while a test waits ends the process mid-test, the tests after
/// it never run, and `swift test` still passes: the one way found for a test process to end as CI's have, though what
/// stops it there isn't known.
@MainActor
public enum MainRunLoop {
    /// Whether a stop no longer ends the process.
    public private(set) static var isKeptRunning = false
    /// The window test begun last. Its suite runs one at a time, so a stop came during it, or after it and before the
    /// suite's next.
    public private(set) static var test: String?
    /// Where a stop the run loop went on through is reported, since a passing run shows nothing else of one: the test
    /// log, which `scripts/desktop/test.sh` lists them from, or a test's own.
    public static var report: (String) -> Void = { stop in
        FileHandle.standardError.write(Data("\(logPrefix)\(stop)\n".utf8))
    }
    /// What `scripts/desktop/test.sh` finds a reported stop by in the test log. Changed here alone, a run that went on
    /// through a stop would list none, like a run nothing stopped.
    public static let logPrefix = "MainRunLoop: "

    /// Shared, so that whoever asks while the run is starting waits for it too.
    private static let started = Task { await start() }

    /// Runs the main run loop inside Swift's own run of it for the rest of the process, so a stop ends one turn of this
    /// run, which begins the next, and never reaches Swift's. Returns once it runs; a suite whose tests host windows
    /// awaits it before each, naming the test.
    public static func keepRunning(for test: String?) async {
        self.test = test
        await started.value
    }

    private static func start() async {
        await withCheckedContinuation { continuation in
            // From a timer of the run loop's own rather than from here: a run begun inside the main dispatch queue's
            // turn, where main-actor code runs, doesn't serve that queue, so no main-actor code would run again. And
            // not from a block given to the run loop, which would never reach the blocks given along with it.
            let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 0, 0, 0) { _ in
                isKeptRunning = true
                continuation.resume()
                // A run with no time limit, on a run loop that always has the main queue to serve, returns only stopped.
                while true {
                    CFRunLoopRunInMode(.defaultMode, .greatestFiniteMagnitude, false)
                    report("the main run loop was stopped during or after \(test ?? "no window test"), and kept running")
                }
            }
            // The default mode alone, which Swift's run is in: not a run of another mode begun from main-actor code.
            CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .defaultMode)
        }
    }
}
