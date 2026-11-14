import AppKit
import MarkneatKit
import Observation

/// The updater's actions, for Settings ▸ Updates, the toolbar gear's badge, Markneat ▸ Check for Updates…, and the
/// "Restart to Update?" prompt. One for the app, in `AppServices`.
@MainActor
@Observable
final class UpdatesModel {
    let manager: AppUpdateManager
    @ObservationIgnored private unowned let services: AppServices
    /// From Install & Relaunch until the install fails, so a second press can't start a second install.
    @ObservationIgnored private var isInstalling = false

    init(manager: AppUpdateManager, services: AppServices) {
        self.manager = manager
        self.services = services
    }

    /// At launch: restores an update an earlier launch staged and offers to install it, then starts the schedule when
    /// automatic checks are on. Turning checks off never hides an update that's ready.
    func start() async {
        await manager.loadStagedUpdateIfAvailable()
        await offerRestartIfReady()
        if services.settings.settings.checksForUpdatesAutomatically {
            manager.startAutomaticChecks()
        }
    }

    /// Follows Settings ▸ Updates' switch, which `SettingsModel` has already saved.
    func checksAutomaticallyChanged(to isOn: Bool) {
        if isOn {
            manager.startAutomaticChecks()
        } else {
            manager.stopAutomaticChecks()
        }
    }

    func check() async {
        await manager.forceCheck()
    }

    func download() async {
        guard await manager.downloadLatestUpdate() != nil else {
            return
        }
        await offerRestartIfReady()
    }

    func cancelDownload() {
        manager.cancelDownload()
    }

    /// After a failure: installs again when the downloaded update is still there, and downloads it (again) otherwise,
    /// as when something removed it.
    func retry() async {
        if let staged = manager.stagedUpdate, FileManager.default.fileExists(atPath: staged.appBundleURL.path) {
            await install()
        } else {
            await download()
        }
    }

    /// Saves every edit, and asks about any that won't save, before the install helper starts rather than when
    /// Markneat quits: once started, the helper installs on whatever quit comes next, so a refused quit would leave it
    /// armed.
    func install() async {
        guard !isInstalling, manager.stagedUpdate != nil else {
            return
        }
        isInstalling = true
        guard await services.lifecycle.confirmQuitForUpdate() else {
            isInstalling = false
            return
        }
        await manager.installDownloadedUpdate()
        // Success quits Markneat; anything else leaves it running, and its next quit asks as any would.
        if case .failed = manager.downloadState {
            services.lifecycle.cancelQuitForUpdate()
            isInstalling = false
        }
    }

    /// Asks whether to install an update that just finished downloading, or that a launch found ready; Later waits
    /// for the next launch to ask again.
    private func offerRestartIfReady() async {
        guard let staged = manager.restartPrompt else {
            return
        }
        manager.dismissRestartPrompt()
        if services.system.askToRestartForUpdate(version: staged.release.version.description) {
            await install()
        }
    }
}

extension AppUpdateManager {
    /// The updater `profile` gets. An ephemeral profile's never reaches GitHub, so tests and demos stay offline; a
    /// debug build only checks, since an update is a release build and would replace "Markneat Dev" with Markneat.
    static func make(for profile: AppStorageProfile) -> AppUpdateManager {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard !profile.isEphemeral else {
            return AppUpdateManager(releaseClient: OfflineReleaseClient(), currentVersion: version)
        }
        let userAgent = "Markneat/\(version ?? "unknown")"
        let releaseClient = GitHubAppUpdateReleaseClient(userAgent: userAgent)
        #if DEBUG
        return AppUpdateManager(releaseClient: releaseClient, currentVersion: version)
        #else
        let target = AppUpdateTarget.running
        return AppUpdateManager(
            releaseClient: releaseClient,
            currentVersion: version,
            downloader: URLSessionAppUpdateDownloader(userAgent: userAgent),
            stager: DefaultAppUpdateStager(updatesDirectory: profile.updatesDirectory, target: target),
            installer: DefaultAppUpdateInstaller(
                updatesDirectory: profile.updatesDirectory,
                target: target,
                terminate: { Task { @MainActor in NSApplication.shared.terminate(nil) } }
            )
        )
        #endif
    }
}

/// Reports no release, for profiles that must stay offline.
private struct OfflineReleaseClient: AppUpdateReleaseClient {
    func latestRelease() async -> AppUpdateReleaseLookupResult {
        .unavailable(.noRelease)
    }
}
