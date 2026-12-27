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

        app.mac.updates.openSettingsFromToolbar()
        #expect(settings.page == .editing)

        await app.mac.updates.check()
        app.mac.updates.openSettingsFromToolbar()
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
        let manager = app.mac.updates.manager

        app.mac.updates.checkFromMenu()

        #expect(app.services.settingsWindow.page == .updates)
        try await waitUntil { manager.badgeState == .updateAvailable }
    }

    @Test
    func aFinishedDownloadOffersARestartThatInstalls() async {
        let installer = StubUpdateInstaller()
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer))
        defer { app.cleanUp() }
        app.system.answersRestartToUpdate = true

        await app.mac.updates.download()

        #expect(app.system.restartOffers == ["1.1.0"])
        #expect(installer.installs == 1)
    }

    /// Later keeps the update ready, for Settings ▸ Updates and the gear, without asking again.
    @Test
    func laterKeepsTheUpdateReady() async {
        let installer = StubUpdateInstaller()
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer))
        defer { app.cleanUp() }
        let manager = app.mac.updates.manager

        await app.mac.updates.download()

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
        await app.mac.updates.download()
        let staged = try #require(manager.stagedUpdate)

        await app.mac.updates.install()
        #expect(manager.downloadState == .failed(AppUpdateFailure(message: "Not signed correctly.")))
        await app.mac.updates.retry()
        #expect(installer.installs == 2)
        #expect(app.system.restartOffers == ["1.1.0"])

        try FileManager.default.removeItem(at: staged.appBundleURL)
        await app.mac.updates.retry()
        #expect(installer.installs == 2)
        // Downloaded again, and offered again.
        #expect(app.system.restartOffers == ["1.1.0", "1.1.0"])
        #expect(manager.downloadState == .readyToInstall(staged))

        installer.failure.withLock { $0 = nil }
        await app.mac.updates.retry()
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

        await app.mac.updates.start()

        #expect(app.system.restartOffers == ["1.1.0"])
        #expect(app.mac.updates.manager.badgeState == .readyToInstall)
        #expect(!app.mac.updates.manager.isChecking)
        #expect(app.mac.updates.manager.status == .idle)
    }

    @Test
    func turningChecksOffIsSavedAndStamped() {
        let app = TestApp(updates: AppUpdateStubs.manager())
        defer { app.cleanUp() }

        app.mac.updates.setChecksAutomatically(false)
        #expect(!app.services.settings.settings.checksForUpdatesAutomatically)
        #expect(app.services.settings.settings.editedAt[.checksForUpdatesAutomatically] != nil)
        app.mac.updates.setChecksAutomatically(true)
        #expect(app.services.settings.settings.checksForUpdatesAutomatically)
        app.mac.updates.manager.stopAutomaticChecks()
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
        await app.mac.updates.download()
        let staged = try #require(manager.stagedUpdate)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        await app.mac.updates.install()
        #expect(manager.downloadState == .installing(staged))
        app.system.answersQuitAnyway = false
        #expect(await !app.mac.prepareToQuit())
        #expect(installer.helperLaunches == 0)
        #expect(manager.downloadState == .readyToInstall(staged))
        // A later quit, refused or not, has no install to start.
        app.system.answersQuitAnyway = true
        #expect(await app.mac.prepareToQuit())
        #expect(installer.helperLaunches == 0)

        await app.mac.updates.install()
        #expect(installer.installs == 2)
        #expect(await app.mac.prepareToQuit())
        #expect(installer.helperLaunches == 1)
        #expect(app.system.quitConfirmations == 3)

        await window.discardUnsavedEdits(then: nil)
        await window.deactivate()
    }

    @Test
    func anInstallWhoseQuitASheetBlocksStopsAndCanStartAgain() async throws {
        let helper = PendingUpdateHelper()
        let installer = StubUpdateInstaller(helper: helper)
        let manager = AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer)
        let app = TestApp(updates: manager, updateHelper: helper)
        defer { app.cleanUp() }
        await app.mac.updates.download()

        await app.mac.updates.install()
        app.mac.updates.quitReturned()

        guard case .failed = manager.downloadState else {
            Issue.record("Expected a failure, got \(manager.downloadState)")
            return
        }
        #expect(await app.mac.prepareToQuit())
        #expect(installer.helperLaunches == 0)

        await app.mac.updates.install()
        #expect(await app.mac.prepareToQuit())
        #expect(installer.helperLaunches == 1)
        #expect(app.system.notices.isEmpty)
    }

    /// Settings, which shows failures, may be closed then.
    @Test(arguments: [false, true])
    func anInstallFromThePromptSaysWhyItStopped(beforeItReturns: Bool) async throws {
        let helper = PendingUpdateHelper()
        let installer = StubUpdateInstaller(helper: helper)
        let app = TestApp(updates: AppUpdateStubs.manager(AppUpdateStubs.newer, installer: installer), updateHelper: helper)
        defer { app.cleanUp() }
        app.system.answersRestartToUpdate = true
        let updates = app.mac.updates
        if beforeItReturns {
            installer.whileInstalling.withLock { $0 = { await updates.quitReturned() } }
        }

        await updates.download()
        if !beforeItReturns {
            updates.quitReturned()
        }

        #expect(app.system.notices.count == 1)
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
        await app.mac.updates.download()

        await app.mac.updates.install()
        #expect(await !app.mac.prepareToQuit())

        guard case .failed(let failure) = manager.downloadState else {
            Issue.record("Expected a failure, got \(manager.downloadState)")
            return
        }
        #expect(failure.message.contains("No zsh."))
        #expect(app.system.quitConfirmations == 0)
    }
}
