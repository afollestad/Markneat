import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The check schedule, which failures it reports, and downloading, staging, and restoring an update, over stubs. The
/// time limit bounds `ScheduleGate`'s waits, so a broken schedule fails rather than hangs.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AppUpdateManagerTests {
    private func feed(_ versions: String...) -> AppUpdateReleaseLookupResult {
        let notes = versions.map { AppUpdateReleaseNote(tagName: "v\($0)", version: AppUpdateVersion(string: $0)!, changelogMarkdown: "Notes \($0)") }
        return .installable(AppUpdateReleaseFeed(latestRelease: release(versions[0]), releaseNotes: notes))
    }

    private func release(_ version: String) -> AppUpdateRelease {
        stubRelease(version, servedFrom: "example.test", bytes: Data())
    }

    private func manager(_ client: StubReleaseClient, gate: ScheduleGate = ScheduleGate(), stager: StubStager? = nil) -> AppUpdateManager {
        AppUpdateManager(
            releaseClient: client,
            currentVersion: "0.1.0",
            downloader: stager.map { _ in StubDownloader() },
            stager: stager,
            installer: stager.map { _ in StubInstaller() },
            scheduleTiming: AppUpdateScheduleTiming(
                automaticCheckInterval: .seconds(21_600),
                now: { Date(timeIntervalSince1970: 1_000) },
                sleep: { try await gate.sleep($0) }
            )
        )
    }

    @Test
    func automaticChecksRunAtStartAndEverySixHours() async throws {
        let client = StubReleaseClient([feed("0.1.0"), feed("0.2.0", "0.1.0")])
        let gate = ScheduleGate()
        let updates = manager(client, gate: gate)

        updates.startAutomaticChecks()
        await gate.waitForSleeps(1)
        #expect(updates.status == .upToDate(release("0.1.0"), currentVersion: try #require(AppUpdateVersion(string: "0.1.0"))))
        #expect(updates.badgeState == .none)
        #expect(updates.lastCheckedAt == Date(timeIntervalSince1970: 1_000))

        gate.wakeAll()
        await gate.waitForSleeps(2)

        #expect(gate.requested == [.seconds(21_600), .seconds(21_600)])
        #expect(await client.calls == 2)
        guard case .updateAvailable(let release, _) = updates.status else {
            Issue.record("Expected an update, got \(updates.status)")
            return
        }
        #expect(release.tagName == "v0.2.0")
        #expect(updates.badgeState == .updateAvailable)
        // Only the notes of releases newer than the running one.
        #expect(updates.releaseNotes.map(\.tagName) == ["v0.2.0"])
        updates.stopAutomaticChecks()
    }

    @Test
    func stoppingCancelsThePendingCheck() async {
        let client = StubReleaseClient([feed("0.1.0")])
        let gate = ScheduleGate()
        let updates = manager(client, gate: gate)
        updates.startAutomaticChecks()
        await gate.waitForSleeps(1)

        updates.stopAutomaticChecks()
        await gate.waitForCancellations(1)

        #expect(await client.calls == 1)
    }

    /// Checks turned off before the first one starts (a launch restoring a staged update first) never run it.
    @Test
    func stoppingBeforeTheFirstCheckSkipsIt() async {
        let client = StubReleaseClient([feed("0.2.0")])
        let stager = GatedStager()
        let updates = AppUpdateManager(
            releaseClient: client,
            currentVersion: "0.1.0",
            downloader: StubDownloader(),
            stager: stager,
            installer: StubInstaller()
        )

        updates.startAutomaticChecks()
        let start = updates.automaticStartTask
        for await _ in stager.loading {
            break
        }
        updates.stopAutomaticChecks()
        stager.finishLoading()
        await start?.value

        #expect(await client.calls == 0)
        #expect(updates.status == .idle)
    }

    /// Being offline isn't news: only a check the person asked for reports a failure.
    @Test
    func onlyManualChecksReportFailures() async {
        let client = StubReleaseClient([.unavailable(.transportFailed("offline"))])
        let gate = ScheduleGate()
        let updates = manager(client, gate: gate)

        updates.startAutomaticChecks()
        await gate.waitForSleeps(1)
        #expect(updates.status == .idle)
        // A failed check never counts as checked.
        #expect(updates.lastCheckedAt == nil)

        await updates.forceCheck()
        #expect(updates.status == .unavailable(.transportFailed("offline")))
        #expect(updates.lastManualFailure == .transportFailed("offline"))
        updates.stopAutomaticChecks()
    }

    @Test
    func aDownloadStagesTheUpdateAndOffersARestart() async throws {
        let updates = manager(StubReleaseClient([feed("0.2.0")]), stager: StubStager())

        let staged = try #require(await updates.downloadLatestUpdate())

        #expect(staged.release.tagName == "v0.2.0")
        #expect(updates.downloadState == .readyToInstall(staged))
        #expect(updates.stagedUpdate == staged)
        #expect(updates.restartPrompt == staged)
        #expect(updates.badgeState == .readyToInstall)
        updates.dismissRestartPrompt()
        #expect(updates.restartPrompt == nil)
        // Dismissing the prompt keeps the update ready.
        #expect(updates.badgeState == .readyToInstall)
    }

    /// A second Download while the first is still checking waits for it: one download, one staging.
    @Test
    func aSecondDownloadJoinsTheFirst() async throws {
        let client = ParkedReleaseClient(answer: feed("0.2.0"))
        let stager = StubStager()
        let updates = AppUpdateManager(
            releaseClient: client,
            currentVersion: "0.1.0",
            downloader: StubDownloader(),
            stager: stager,
            installer: StubInstaller()
        )
        let first = Task { await updates.downloadLatestUpdate() }
        for await _ in client.asked {
            break
        }
        let (secondStarted, started) = AsyncStream<Void>.makeStream()
        let second = Task {
            started.yield()
            return await updates.downloadLatestUpdate()
        }
        // Resumes only once the second call has suspended inside `downloadLatestUpdate`.
        for await _ in secondStarted {
            break
        }

        client.answerNow()
        let firstStaged = await first.value
        let secondStaged = await second.value

        #expect(firstStaged != nil)
        #expect(secondStaged == firstStaged)
        #expect(stager.stagings.withLock { $0 } == 1)
    }

    @Test
    func downloadingWithNothingNewerFails() async {
        let updates = manager(StubReleaseClient([feed("0.1.0")]), stager: StubStager())

        #expect(await updates.downloadLatestUpdate() == nil)
        guard case .failed(let failure) = updates.downloadState else {
            Issue.record("Expected a failure, got \(updates.downloadState)")
            return
        }
        #expect(failure.message.contains("No newer version"), "\(failure.message)")
    }

    /// A download whose check fails says why, rather than that nothing is newer.
    @Test
    func aDownloadWhoseCheckFailsSaysWhy() async {
        let updates = manager(StubReleaseClient([.unavailable(.transportFailed("offline"))]), stager: StubStager())

        #expect(await updates.downloadLatestUpdate() == nil)
        #expect(updates.downloadState == .failed(AppUpdateFailure(message: AppUpdateUnavailableReason.transportFailed("offline").message)))
    }

    @Test
    func aCheckOnlyBuildCantDownload() async {
        let updates = manager(StubReleaseClient([feed("0.2.0")]))
        #expect(!updates.canInstall)

        _ = await updates.downloadLatestUpdate()

        #expect(updates.downloadState == .failed(AppUpdateFailure(message: "This build of Markneat can't download updates.")))
    }

    /// Cancelled once the download is done but before staging, which removes downloads, the download still goes.
    @Test
    func aDownloadCancelledBeforeStagingRemovesItsFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let downloader = ParkedDownloader(folder: folder.url)
        let updates = AppUpdateManager(
            releaseClient: StubReleaseClient([feed("0.2.0")]),
            currentVersion: "0.1.0",
            downloader: downloader,
            stager: StubStager(),
            installer: StubInstaller()
        )
        let download = Task { await updates.downloadLatestUpdate() }
        for await _ in downloader.started {
            break
        }

        updates.cancelDownload()

        #expect(await download.value == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).isEmpty)
    }

    /// A copy that couldn't be replaced where it runs says why before downloading anything.
    @Test
    func aCopyThatCantBeReplacedDownloadsNothing() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let problem = "Move Markneat into Applications before installing updates."
        let updates = AppUpdateManager(
            releaseClient: StubReleaseClient([feed("0.2.0")]),
            currentVersion: "0.1.0",
            downloader: ParkedDownloader(folder: folder.url),
            stager: StubStager(),
            installer: StubInstaller(),
            installLocationProblem: { problem }
        )
        #expect(updates.installLocationProblem == problem)

        #expect(await updates.downloadLatestUpdate() == nil)

        #expect(updates.downloadState == .failed(AppUpdateFailure(message: problem)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).isEmpty)
    }

    @Test
    func anUpdateStagedByAnEarlierLaunchIsRestored() async {
        let stager = StubStager()
        let staged = StagedAppUpdate(
            release: release("0.2.0"),
            appBundleURL: URL(fileURLWithPath: "/tmp/Staged/v0.2.0/Markneat.app"),
            stagedAt: Date(timeIntervalSince1970: 0)
        )
        stager.restored.withLock { $0 = staged }
        let updates = manager(StubReleaseClient([feed("0.2.0")]), stager: stager)
        #expect(updates.canInstall)

        await updates.loadStagedUpdateIfAvailable()

        #expect(updates.stagedUpdate == staged)
        #expect(updates.badgeState == .readyToInstall)
        #expect(updates.restartPrompt == staged)
    }
}

private actor StubReleaseClient: AppUpdateReleaseClient {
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
private final class ParkedReleaseClient: AppUpdateReleaseClient {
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

private struct StubDownloader: AppUpdateDownloading {
    func download(release: AppUpdateRelease, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        await progress(1)
        return URL(fileURLWithPath: "/tmp/never-read.zip")
    }
}

private final class StubStager: AppUpdateStaging {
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
private final class ParkedDownloader: AppUpdateDownloading {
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
private final class GatedStager: AppUpdateStaging {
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

private struct StubInstaller: AppUpdateInstalling {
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
