import Foundation
@testable import MarkneatKit
import MarkneatKitMac
import MarkneatTestSupport
import Testing

@testable import Markneat

/// The updater as the app drives it: the gear and the menu, the restart prompt, and quitting to install.
@MainActor
struct UpdatesModelTests {
    /// The badged gear goes straight to Updates; the plain one keeps Settings' last page.
    @Test
    func theGearOpensUpdatesOnlyWhileItHasABadge() async {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer))
        defer { app.cleanUp() }
        let settings = app.services.settingsWindow
        settings.page = .editing

        settings.openFromToolbar()
        #expect(settings.page == .editing)

        await app.services.updates.check()
        settings.openFromToolbar()
        #expect(settings.page == .updates)
    }

    /// Updates offers Download only where an update could install; elsewhere it says why not.
    @Test
    func theActionRowSaysWhyAnUpdateCantInstall() async {
        let problem = "Markneat's folder isn't writable, so the update can't replace it."
        let blocked = AppUpdateStubs.manager(AppUpdateStubs.newer, installLocationProblem: problem)
        let checkOnly = AppUpdateStubs.checkOnlyManager(AppUpdateStubs.newer)
        let installable = AppUpdateStubs.manager(AppUpdateStubs.newer)
        for manager in [blocked, checkOnly, installable] {
            await manager.forceCheck()
        }

        #expect(UpdateAction(blocked) == .cannotInstall(problem))
        #expect(UpdateAction(checkOnly) == .cannotInstall("Development builds check for updates but don't install them."))
        #expect(UpdateAction(installable) == .download(version: "1.1.0"))
    }

    @Test
    func checkForUpdatesShowsUpdatesAndChecks() async throws {
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer))
        defer { app.cleanUp() }
        let manager = app.services.updates.manager

        app.services.settingsWindow.checkForUpdates()

        #expect(app.services.settingsWindow.page == .updates)
        try await waitUntil { manager.badgeState == .updateAvailable }
    }

    @Test
    func aFinishedDownloadOffersARestartThatInstalls() async {
        let installer = StubUpdateInstaller()
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer))
        defer { app.cleanUp() }
        app.system.answersRestartToUpdate = true

        await app.services.updates.download()

        #expect(app.system.restartOffers == ["1.1.0"])
        #expect(installer.installs == 1)
    }

    /// Later keeps the update ready, for Settings ▸ Updates and the gear, without asking again.
    @Test
    func laterKeepsTheUpdateReady() async {
        let installer = StubUpdateInstaller()
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer))
        defer { app.cleanUp() }
        let manager = app.services.updates.manager

        await app.services.updates.download()

        #expect(app.system.restartOffers == ["1.1.0"])
        #expect(installer.installs == 0)
        #expect(manager.badgeState == .readyToInstall)
        #expect(manager.restartPrompt == nil)
    }

    /// Try Again after a failed install installs the update already downloaded, rather than downloading it again; once
    /// something has removed that download, it downloads the update afresh.
    @Test
    func tryAgainAfterAFailedInstallInstallsWhatsStillThere() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let installer = StubUpdateInstaller()
        installer.failure.withLock { $0 = AppUpdateFailure(message: "Not signed correctly.") }
        let manager = AppUpdateStubs.manager(AppUpdateStubs.newer, stager: StubUpdateStager(root: folder.url), installer: installer)
        let app = TestApp(updates: manager)
        defer { app.cleanUp() }
        await app.services.updates.download()
        let staged = try #require(manager.stagedUpdate)

        await app.services.updates.install()
        #expect(manager.downloadState == .failed(AppUpdateFailure(message: "Not signed correctly.")))
        await app.services.updates.retry()
        #expect(installer.installs == 2)
        #expect(app.system.restartOffers == ["1.1.0"])

        try FileManager.default.removeItem(at: staged.appBundleURL)
        await app.services.updates.retry()
        #expect(installer.installs == 2)
        // Downloaded again, and offered again.
        #expect(app.system.restartOffers == ["1.1.0", "1.1.0"])
        #expect(manager.downloadState == .readyToInstall(staged))

        installer.failure.withLock { $0 = nil }
        await app.services.updates.retry()
        #expect(installer.installs == 3)
        #expect(manager.downloadState == .installing(staged))
    }

    /// A launch offers to install what an earlier one downloaded, and checks on its schedule only while that's on.
    @Test
    func launchOffersAnUpdateAnEarlierLaunchStaged() async {
        let stager = StubUpdateStager()
        stager.restored.withLock {
            $0 = StagedAppUpdate(
                release: AppUpdateStubs.release,
                appBundleURL: URL(fileURLWithPath: "/Staged/v1.1.0/Markneat.app"),
                stagedAt: Date(timeIntervalSince1970: 0)
            )
        }
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, stager: stager))
        defer { app.cleanUp() }
        app.services.settings.update { $0.checksForUpdatesAutomatically = false }

        await app.services.updates.start()

        #expect(app.system.restartOffers == ["1.1.0"])
        #expect(app.services.updates.manager.badgeState == .readyToInstall)
        #expect(!app.services.updates.manager.isChecking)
        #expect(app.services.updates.manager.status == .idle)
    }

    @Test
    func turningChecksOffIsSavedAndStamped() {
        let app = TestApp(updates: AppUpdateStubs.manager())
        defer { app.cleanUp() }
        let settings = app.services.settingsWindow

        settings.setChecksForUpdatesAutomatically(false)
        #expect(!app.services.settings.settings.checksForUpdatesAutomatically)
        #expect(app.services.settings.settings.editedAt[.checksForUpdatesAutomatically] != nil)
        settings.setChecksForUpdatesAutomatically(true)
        #expect(app.services.settings.settings.checksForUpdatesAutomatically)
        app.services.updates.manager.stopAutomaticChecks()
    }

    /// The install helper starts only once the quit installing asks for goes ahead, after the quit has asked about
    /// edits that won't save; refusing that quit puts the update back, ready, with no helper left to install on a
    /// later quit.
    @Test
    func theHelperStartsOnlyOnceTheQuitGoesAhead() async throws {
        let helper = PendingUpdateHelper()
        let installer = StubUpdateInstaller(helper: helper)
        let manager = AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer)
        let app = TestApp(updates: manager, updateHelper: helper)
        defer { app.cleanUp() }
        await app.services.updates.download()
        let staged = try #require(manager.stagedUpdate)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        await app.services.updates.install()
        #expect(manager.downloadState == .installing(staged))
        app.system.answersQuitAnyway = false
        #expect(await !app.services.lifecycle.prepareToQuit())
        #expect(installer.helperLaunches == 0)
        #expect(manager.downloadState == .readyToInstall(staged))
        // A later quit, refused or not, has no install to start.
        app.system.answersQuitAnyway = true
        #expect(await app.services.lifecycle.prepareToQuit())
        #expect(installer.helperLaunches == 0)

        await app.services.updates.install()
        #expect(installer.installs == 2)
        #expect(await app.services.lifecycle.prepareToQuit())
        #expect(installer.helperLaunches == 1)
        #expect(app.system.quitConfirmations == 3)

        await window.discardUnsavedEdits(then: nil)
        await window.deactivate()
    }

    /// A helper that won't start keeps Markneat running, and says so.
    @Test
    func aHelperThatWontStartKeepsMarkneatRunning() async throws {
        let helper = PendingUpdateHelper()
        let installer = StubUpdateInstaller(helper: helper)
        installer.launchFailure.withLock { $0 = AppUpdateFailure(message: "No zsh.") }
        let manager = AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer)
        let app = TestApp(updates: manager, updateHelper: helper)
        defer { app.cleanUp() }
        await app.services.updates.download()

        await app.services.updates.install()
        #expect(await !app.services.lifecycle.prepareToQuit())

        guard case .failed(let failure) = manager.downloadState else {
            Issue.record("Expected a failure, got \(manager.downloadState)")
            return
        }
        #expect(failure.message.contains("No zsh."))
        #expect(app.system.quitConfirmations == 0)
    }
}
