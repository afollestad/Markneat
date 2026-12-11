import Foundation
import Synchronization

@testable import MarkneatKit
@testable import MarkneatKitMac

// The updater stand-ins `AppUpdateManagerTests` drives the manager with.

actor StubReleaseClient: AppUpdateReleaseClient {
    private let results: [AppUpdateReleaseLookupResult]
    private(set) var calls = 0

    init(_ results: [AppUpdateReleaseLookupResult]) {
        self.results = results
    }

    func latestRelease() async -> AppUpdateReleaseLookupResult {
        defer { calls += 1 }
        return results[min(calls, results.count - 1)]
    }
}

/// Answers `answer` once `answerNow` is called, saying on `asked` each time it's asked.
final class ParkedReleaseClient: AppUpdateReleaseClient {
    let asked: AsyncStream<Void>
    private let askedContinuation: AsyncStream<Void>.Continuation
    private let answered: AsyncStream<Void>
    private let answeredContinuation: AsyncStream<Void>.Continuation
    private let answer: AppUpdateReleaseLookupResult

    init(answer: AppUpdateReleaseLookupResult) {
        self.answer = answer
        (asked, askedContinuation) = AsyncStream.makeStream()
        (answered, answeredContinuation) = AsyncStream.makeStream()
    }

    func answerNow() {
        answeredContinuation.finish()
    }

    func latestRelease() async -> AppUpdateReleaseLookupResult {
        askedContinuation.yield()
        for await _ in answered {}
        return answer
    }
}

struct StubDownloader: AppUpdateDownloading {
    func download(release: AppUpdateRelease, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        await progress(1)
        return URL(fileURLWithPath: "/tmp/never-read.zip")
    }
}

final class StubStager: AppUpdateStaging {
    let restored = Mutex<StagedAppUpdate?>(nil)
    let stagings = Mutex(0)

    func stageDownloadedUpdate(release: AppUpdateRelease, downloadedZIPURL: URL) async throws -> StagedAppUpdate {
        stagings.withLock { $0 += 1 }
        return StagedAppUpdate(
            release: release,
            appBundleURL: URL(fileURLWithPath: "/tmp/Staged/\(release.tagName)/Markneat.app"),
            stagedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func loadValidatedStagedUpdate() async throws -> StagedAppUpdate? {
        restored.withLock { $0 }
    }
}

/// Writes a download into a folder of its own under `folder`, says so on `started`, then parks until cancelled and
/// returns it anyway, as a download that finished just as it was cancelled would.
final class ParkedDownloader: AppUpdateDownloading {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let folder: URL

    init(folder: URL) {
        self.folder = folder
        (started, startedContinuation) = AsyncStream.makeStream()
    }

    func download(release: AppUpdateRelease, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        let zip = folder.appendingPathComponent(UUID().uuidString).appendingPathComponent("Markneat.app.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: zip)
        startedContinuation.yield()
        let (parked, _) = AsyncStream<Void>.makeStream()
        // Ends when the download's task is cancelled.
        for await _ in parked {}
        return zip
    }
}

/// A stager with nothing staged whose load says so on `loading`, then waits for `finishLoading`.
final class GatedStager: AppUpdateStaging {
    let loading: AsyncStream<Void>
    private let loadingContinuation: AsyncStream<Void>.Continuation
    private let finished: AsyncStream<Void>
    private let finishedContinuation: AsyncStream<Void>.Continuation

    init() {
        (loading, loadingContinuation) = AsyncStream.makeStream()
        (finished, finishedContinuation) = AsyncStream.makeStream()
    }

    func finishLoading() {
        finishedContinuation.yield()
    }

    func stageDownloadedUpdate(release: AppUpdateRelease, downloadedZIPURL: URL) async throws -> StagedAppUpdate {
        throw AppUpdateFailure(message: "Not staged in this test.")
    }

    func loadValidatedStagedUpdate() async throws -> StagedAppUpdate? {
        loadingContinuation.yield()
        for await _ in finished {
            break
        }
        return nil
    }
}

struct StubInstaller: AppUpdateInstalling {
    func installAndRelaunch(stagedUpdate: StagedAppUpdate) async throws {}
}

/// A sleep the test wakes by hand. A check reaching its next sleep is the checkpoint that it has applied its result.
final class ScheduleGate: Sendable {
    private struct State {
        var sleepers: [UUID: CheckedContinuation<Void, any Error>] = [:]
        var cancelled: Set<UUID> = []
        var waiters: [CheckedContinuation<Void, Never>] = []
        var requested: [Duration] = []
        var cancellations = 0
    }

    private let state = Mutex(State())

    var requested: [Duration] {
        state.withLock { $0.requested }
    }

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        signal { $0.requested.append(duration) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let cancelledAlready = state.withLock { state in
                    guard state.cancelled.remove(id) == nil else {
                        return true
                    }
                    state.sleepers[id] = continuation
                    return false
                }
                if cancelledAlready {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                let sleeper = state.sleepers.removeValue(forKey: id)
                if sleeper == nil {
                    state.cancelled.insert(id)
                }
                return sleeper
            }
            signal { $0.cancellations += 1 }
            sleeper?.resume(throwing: CancellationError())
        }
    }

    func wakeAll() {
        let woken = state.withLock { state in
            defer { state.sleepers = [:] }
            return Array(state.sleepers.values)
        }
        for sleeper in woken {
            sleeper.resume()
        }
    }

    func waitForSleeps(_ count: Int) async {
        await wait { $0.requested.count >= count }
    }

    func waitForCancellations(_ count: Int) async {
        await wait { $0.cancellations >= count }
    }

    /// Returns once `isDone` holds, or once the test is cancelled (its time limit), so a broken schedule fails the
    /// test rather than hanging it.
    private func wait(until isDone: @escaping @Sendable (State) -> Bool) async {
        while !state.withLock({ isDone($0) }), !Task.isCancelled {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let done = state.withLock { state in
                        // Checked under the lock the cancellation handler takes, so a waiter is never added after it ran.
                        guard !isDone(state), !Task.isCancelled else {
                            return true
                        }
                        state.waiters.append(continuation)
                        return false
                    }
                    if done {
                        continuation.resume()
                    }
                }
            } onCancel: {
                signal { _ in }
            }
        }
    }

    private func signal(_ change: (inout State) -> Void) {
        let waiters = state.withLock { state in
            change(&state)
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }
}
