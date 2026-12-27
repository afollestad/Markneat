import AppKit
import MarkneatKit
import MarkneatKitMac
import Observation
import Synchronization

/// The updater's actions, for Settings ▸ Updates, the toolbar gear's badge, Markneat ▸ Check for Updates…, and the
/// "Restart to Update?" prompt. One for the app, in `MacServices`.
@MainActor
@Observable
final class UpdatesModel {
    let manager: AppUpdateManager
    @ObservationIgnored private unowned let mac: MacServices
    @ObservationIgnored private let helper: PendingUpdateHelper
    /// From Install & Relaunch until the install fails or its quit is refused, so a second press can't start a second
    /// install.
    @ObservationIgnored private var isInstalling = false
    /// Whether the prompt started the install: a failure shows only in Settings, which may not be open then.
    @ObservationIgnored private var isFromPrompt = false

    init(manager: AppUpdateManager, helper: PendingUpdateHelper, mac: MacServices) {
        self.manager = manager
        self.helper = helper
        self.mac = mac
    }

    /// At launch: restores an update an earlier launch staged and offers to install it, then starts the schedule when
    /// automatic checks are on. Turning checks off never hides an update that's ready.
    func start() async {
        await manager.loadStagedUpdateIfAvailable()
        await offerRestartIfReady()
        if mac.services.settings.settings.checksForUpdatesAutomatically {
            manager.startAutomaticChecks()
        }
    }

    /// Settings ▸ Updates' switch.
    var checksAutomatically: Bool {
        mac.services.settings.settings.checksForUpdatesAutomatically
    }

    func setChecksAutomatically(_ isOn: Bool) {
        mac.services.settings.update { $0.checksForUpdatesAutomatically = isOn }
        if isOn {
            manager.startAutomaticChecks()
        } else {
            manager.stopAutomaticChecks()
        }
    }

    func check() async {
        await manager.forceCheck()
    }

    /// Markneat ▸ Check for Updates…: Settings on Updates, checking.
    func checkFromMenu() {
        mac.services.settingsWindow.page = .updates
        Task { await check() }
    }

    /// For the toolbar's gear: while it shows a badge, Settings opens on Updates; otherwise where it was.
    func openSettingsFromToolbar() {
        if manager.badgeState != .none {
            mac.services.settingsWindow.page = .updates
        }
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

    /// Checks the update and the app it replaces, then quits: the quit saves every edit and asks about any that won't
    /// save, as any quit does, and the install helper starts only once it goes ahead (`quitDecided`).
    func install() async {
        await install(isFromPrompt: false)
    }

    private func install(isFromPrompt: Bool) async {
        guard !isInstalling, manager.stagedUpdate != nil else {
            return
        }
        isInstalling = true
        self.isFromPrompt = isFromPrompt
        await manager.installDownloadedUpdate()
        // Unless its quit came back first, which said so.
        if isInstalling, case .failed(let failure) = manager.downloadState {
            isInstalling = false
            tell(failure)
        }
    }

    private func stop(_ failure: AppUpdateFailure) {
        manager.installStopped(failure: failure)
        tell(failure)
    }

    private func tell(_ failure: AppUpdateFailure) {
        if isFromPrompt {
            mac.system.showNotice("Markneat couldn't install the update.", detail: failure.message)
        }
    }

    /// Settles an install waiting on this quit, and returns whether to quit. Going ahead starts the helper, which then
    /// waits for Markneat to exit; a refused quit puts the update back, ready to install, rather than leaving a helper
    /// that would install on whatever quit came next.
    func quitDecided(_ shouldQuit: Bool) -> Bool {
        guard let launch = helper.take() else {
            return shouldQuit
        }
        isInstalling = false
        guard shouldQuit else {
            manager.installStopped()
            return false
        }
        do {
            try launch()
            return true
        } catch {
            stop(AppUpdateFailure(message: "The installer couldn't start. \(error.localizedDescription)"))
            return false
        }
    }

    /// After the quit an install asked for came back. One never decided was turned down by AppKit itself, as it does with a
    /// sheet open, so the install stops, saying why.
    func quitReturned() {
        guard helper.take() != nil else {
            return
        }
        isInstalling = false
        stop(AppUpdateFailure(message: "Markneat can't quit while a dialog is open. Close it, then try again from Settings ▸ Updates."))
    }

    /// Asks whether to install an update that just finished downloading, or that a launch found ready; Later waits
    /// for the next launch to ask again.
    private func offerRestartIfReady() async {
        guard let staged = manager.restartPrompt else {
            return
        }
        manager.dismissRestartPrompt()
        if await mac.system.askToRestartForUpdate(version: staged.release.version.description) {
            await install(isFromPrompt: true)
        }
    }
}

extension AppUpdateManager {
    /// The updater `profile` gets. An ephemeral profile's never reaches GitHub, so tests and demos stay offline; a
    /// debug build only checks, since an update is a release build and would replace "Markneat Dev" with Markneat. The
    /// installer hands its helper to `helper` rather than starting it, for `UpdatesModel.quitDecided`.
    static func make(for profile: AppStorageProfile, helper: PendingUpdateHelper) -> AppUpdateManager {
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
                launchHelper: { script, arguments in
                    helper.hold { try DefaultAppUpdateInstaller.launchWithZsh(script, arguments) }
                },
                // Never in a task: the quit waits for one that saves (`applicationShouldTerminate`), which couldn't start until
                // this one ended.
                terminate: {
                    RunLoop.main.perform {
                        MainActor.assumeIsolated {
                            NSApplication.shared.terminate(nil)
                            MacServices.shared.updates.quitReturned()
                        }
                    }
                }
            ),
            installLocationProblem: { target.installLocationProblem() }
        )
        #endif
    }
}

/// The install helper, held from when the installer has checked the update until the quit it asks for is decided.
/// Thread-safe: the installer hands it over off the main actor.
nonisolated final class PendingUpdateHelper: Sendable {
    private let launch = Mutex<(@Sendable () throws -> Void)?>(nil)

    func hold(_ launch: @escaping @Sendable () throws -> Void) {
        self.launch.withLock { $0 = launch }
    }

    /// The held helper's launch, if any, which is no longer held.
    func take() -> (@Sendable () throws -> Void)? {
        launch.withLock { held in
            defer { held = nil }
            return held
        }
    }
}

/// Reports no release, for profiles that must stay offline.
private struct OfflineReleaseClient: AppUpdateReleaseClient {
    func latestRelease() async -> AppUpdateReleaseLookupResult {
        .unavailable(.noRelease)
    }
}
