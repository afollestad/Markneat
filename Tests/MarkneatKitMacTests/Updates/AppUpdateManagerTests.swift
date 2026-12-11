import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
@testable import MarkneatKitMac
import MarkneatTestSupport

/// The check schedule, which failures it reports, and downloading, staging, and restoring an update, over stubs. The
/// time limit bounds `ScheduleGate`'s waits, so a broken schedule fails rather than hangs.
@MainActor
@Suite(.timeLimit(.minutes(5)))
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

    /// A download whose check fails says why in Status, once, rather than that nothing is newer.
    @Test
    func aDownloadWhoseCheckFailsSaysWhyOnce() async {
        let updates = manager(StubReleaseClient([.unavailable(.transportFailed("offline"))]), stager: StubStager())

        #expect(await updates.downloadLatestUpdate() == nil)
        #expect(updates.status == .unavailable(.transportFailed("offline")))
        #expect(updates.downloadState == .idle)
    }

    /// A check the person asks for clears an older failure: what shows is what can be done now.
    @Test
    func aManualCheckClearsAnOldFailure() async throws {
        let updates = AppUpdateManager(
            releaseClient: StubReleaseClient([feed("0.2.0")]),
            currentVersion: "0.1.0",
            downloader: StubDownloader(),
            stager: GatedStager(),
            installer: StubInstaller()
        )
        _ = await updates.downloadLatestUpdate()
        #expect(updates.downloadState == .failed(AppUpdateFailure(message: "Not staged in this test.")))

        await updates.runCheck(trigger: .automatic)
        #expect(updates.downloadState == .failed(AppUpdateFailure(message: "Not staged in this test.")))
        await updates.forceCheck()
        #expect(updates.downloadState == .idle)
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
        // A time limit ends the loop before the download starts, which cancelling now would miss, parking it for good.
        try Task.checkCancellation()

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
