import Foundation
import MarkneatKit
import MarkneatKitMac
import Synchronization

@testable import Markneat

/// An `AppUpdateManager` for view and view-model tests: running 1.0.0, answering every check with `lookup`, and staging
/// without touching disk. `holdsDownload` parks a download at 40% so a test can show it mid-flight; `stager` can hand
/// back an update an earlier launch staged, and `installer` stands in for the helper that would quit Markneat.
@MainActor
enum AppUpdateStubs {
    static let release = AppUpdateRelease(
        tagName: "v1.1.0",
        version: AppUpdateVersion(string: "1.1.0")!,
        changelogMarkdown: "- **Tables**: paste a spreadsheet's cells as rows.\n- Faster opening for large files.",
        htmlURL: URL(string: "https://github.com/afollestad/markneat/releases/tag/v1.1.0")!,
        asset: AppUpdateReleaseAsset(
            name: "Markneat.app.zip",
            downloadURL: URL(string: "https://example.test/Markneat.app.zip")!,
            size: 10,
            digest: AppUpdateReleaseAssetDigest(sha256HexDigest: String(repeating: "ab", count: 32))!
        )
    )

    static var newer: AppUpdateReleaseLookupResult {
        .installable(AppUpdateReleaseFeed(
            latestRelease: release,
            releaseNotes: [
                AppUpdateReleaseNote(tagName: "v1.1.0", version: release.version, changelogMarkdown: release.changelogMarkdown),
                AppUpdateReleaseNote(
                    tagName: "v1.0.1",
                    version: AppUpdateVersion(string: "1.0.1")!,
                    changelogMarkdown: "Fixes links in a note moved to another workspace."
                )
            ]
        ))
    }

    /// The newest release is the running one.
    static var current: AppUpdateReleaseLookupResult {
        let running = AppUpdateRelease(
            tagName: "v1.0.0",
            version: AppUpdateVersion(string: "1.0.0")!,
            changelogMarkdown: "",
            htmlURL: release.htmlURL,
            asset: release.asset
        )
        return .installable(AppUpdateReleaseFeed(latestRelease: running, releaseNotes: []))
    }

    static func manager(
        _ lookup: AppUpdateReleaseLookupResult = .unavailable(.noRelease),
        holdsDownload: Bool = false,
        stager: StubUpdateStager = StubUpdateStager(),
        installer: StubUpdateInstaller = StubUpdateInstaller(),
        installLocationProblem: String? = nil
    ) -> AppUpdateManager {
        AppUpdateManager(
            releaseClient: FixedReleaseClient(lookup: lookup),
            currentVersion: "1.0.0",
            downloader: StubUpdateDownloader(holds: holdsDownload),
            stager: stager,
            installer: installer,
            installLocationProblem: { installLocationProblem },
            scheduleTiming: AppUpdateScheduleTiming(automaticCheckInterval: .seconds(21_600), now: { Date(timeIntervalSince1970: 0) }, sleep: { _ in
                try await Task.sleep(for: .seconds(86_400 * 365))
            })
        )
    }
}

extension AppUpdateStubs {
    /// A manager as a debug build has one: it checks, answering with `lookup`, and can't download or install.
    static func checkOnlyManager(_ lookup: AppUpdateReleaseLookupResult) -> AppUpdateManager {
        AppUpdateManager(releaseClient: FixedReleaseClient(lookup: lookup), currentVersion: "1.0.0")
    }
}

/// Counts installs instead of checking the update and quitting, failing each with `failure` while it's set. Given a
/// `helper`, each install hands it a stand-in for the install helper, as the live installer does, which counts its
/// launches and fails with `launchFailure` while that's set.
final class StubUpdateInstaller: AppUpdateInstalling {
    private let helper: PendingUpdateHelper?
    private let count = Mutex(0)
    private let launchCount = Mutex(0)
    let failure = Mutex<AppUpdateFailure?>(nil)
    let launchFailure = Mutex<AppUpdateFailure?>(nil)
    /// Runs before an install returns, as a quit a sheet blocks can.
    let whileInstalling = Mutex<(@Sendable () async -> Void)?>(nil)

    init(helper: PendingUpdateHelper? = nil) {
        self.helper = helper
    }

    var installs: Int {
        count.withLock { $0 }
    }

    var helperLaunches: Int {
        launchCount.withLock { $0 }
    }

    func installAndRelaunch(stagedUpdate: StagedAppUpdate) async throws {
        count.withLock { $0 += 1 }
        if let failure = failure.withLock({ $0 }) {
            throw failure
        }
        helper?.hold { [self] in
            if let failure = launchFailure.withLock({ $0 }) {
                throw failure
            }
            launchCount.withLock { $0 += 1 }
        }
        await whileInstalling.withLock { $0 }?()
    }
}

/// Stages without verifying anything, as an empty `Markneat.app` folder under `root` when one is given (the path alone
/// otherwise), and hands back `restored` as the update an earlier launch staged.
final class StubUpdateStager: AppUpdateStaging {
    let restored = Mutex<StagedAppUpdate?>(nil)
    private let root: URL?

    init(root: URL? = nil) {
        self.root = root
    }

    func stageDownloadedUpdate(release: AppUpdateRelease, downloadedZIPURL: URL) async throws -> StagedAppUpdate {
        let app = (root ?? URL(fileURLWithPath: "/Staged")).appendingPathComponent("\(release.tagName)/Markneat.app", isDirectory: true)
        if root != nil {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        }
        return StagedAppUpdate(release: release, appBundleURL: app, stagedAt: Date(timeIntervalSince1970: 0))
    }

    func loadValidatedStagedUpdate() async throws -> StagedAppUpdate? {
        restored.withLock { $0 }
    }
}

private struct FixedReleaseClient: AppUpdateReleaseClient {
    let lookup: AppUpdateReleaseLookupResult

    func latestRelease() async -> AppUpdateReleaseLookupResult {
        lookup
    }
}

private struct StubUpdateDownloader: AppUpdateDownloading {
    let holds: Bool

    func download(release: AppUpdateRelease, progress: @escaping @Sendable (Double) async -> Void) async throws -> URL {
        await progress(0.4)
        if holds {
            // Parks until the download is cancelled.
            try await Task.sleep(for: .seconds(86_400 * 365))
        }
        return URL(fileURLWithPath: "/dev/null")
    }
}
