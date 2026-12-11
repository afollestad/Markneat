import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
@testable import MarkneatKitMac
import MarkneatTestSupport

/// Staging and installing against fake bundles in a temporary folder, with every `ditto`, `codesign`, and `spctl`
/// answered by `StubCommands`, so no real app is ever extracted, verified, or replaced.
struct AppUpdateStagingTests {
    // MARK: - Staging

    @Test
    func aValidUpdateIsStagedAndRestoredOnTheNextLaunch() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))

        let staged = try await fixture.stager(target).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)
        let restored = try await fixture.stager(target).loadValidatedStagedUpdate()

        #expect(staged.appBundleURL.standardizedFileURL == fixture.updates.appendingPathComponent("Staged/v0.2.0/Markneat.app").standardizedFileURL)
        #expect(FileManager.default.fileExists(atPath: staged.appBundleURL.appendingPathComponent("Contents/Info.plist").path))
        #expect(restored == staged)
        // The download is removed once staged.
        #expect(!FileManager.default.fileExists(atPath: zip.deletingLastPathComponent().path))
        let tools = fixture.commands.invocations.map(\.tool)
        #expect(tools.contains("ditto") && tools.contains("spctl") && tools.contains("codesign"), "\(tools)")
    }

    @Test
    func anUpdateThatIsntThisAppOrThisVersionIsRejected() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let foreign = try fixture.makeApp(in: "Foreign", identifier: "com.example.other", version: "0.2.0")
        let wrongVersion = try fixture.makeApp(in: "Wrong", version: "0.3.0")
        let older = try fixture.makeApp(in: "Older", version: "0.1.0")

        let foreignMessage = await failure { try await fixture.stage(target, "0.2.0", extracting: foreign) }
        let versionMessage = await failure { try await fixture.stage(target, "0.2.0", extracting: wrongVersion) }
        let olderMessage = await failure { try await fixture.stage(target, "0.1.0", extracting: older) }

        #expect(foreignMessage.contains("bundle identifier"), "\(foreignMessage)")
        #expect(versionMessage.contains("doesn't match v0.2.0"), "\(versionMessage)")
        #expect(olderMessage.contains("isn't newer"), "\(olderMessage)")
        #expect(!FileManager.default.fileExists(atPath: fixture.metadataURL.path))
    }

    @Test
    func aBadSignatureOrAnotherTeamIsRejected() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let built = try fixture.makeApp(in: "Built", version: "0.2.0")

        fixture.commands.state.withLock { $0.verifyFails = true }
        let unsigned = await failure { try await fixture.stage(target, "0.2.0", extracting: built) }
        fixture.commands.state.withLock { state in
            state.verifyFails = false
            state.updateTeam = "OTHERTEAM"
        }
        let otherTeam = await failure { try await fixture.stage(target, "0.2.0", extracting: built) }

        #expect(unsigned.contains("code signature is invalid"), "\(unsigned)")
        #expect(otherTeam.contains("same team"), "\(otherTeam)")
    }

    @Test
    func aDevelopmentBuildCantBeUpdated() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target(folder: "repo/.build/app/release")
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))

        let message = await failure {
            _ = try await fixture.stager(target).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)
        }

        #expect(message.contains("development build"), "\(message)")
        // Refused before anything else, the download still goes.
        #expect(!FileManager.default.fileExists(atPath: zip.deletingLastPathComponent().path))
    }

    /// The install helper relaunches before it cleans up, so an update no newer than the running app was installed.
    @Test
    func anAlreadyInstalledStagedUpdateIsCleanedUpQuietly() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))
        let staged = try await fixture.stager(try fixture.target()).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)

        let afterInstall = try await fixture.stager(try fixture.target(version: "0.2.0", folder: "Installed")).loadValidatedStagedUpdate()

        #expect(afterInstall == nil)
        #expect(!FileManager.default.fileExists(atPath: staged.appBundleURL.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.metadataURL.path))
    }

    /// A staged update that no longer validates goes entirely, rather than leaving an app nothing would find again.
    @Test
    func aStagedUpdateThatNoLongerValidatesIsRemoved() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))
        let staged = try await fixture.stager(target).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)

        fixture.commands.state.withLock { $0.verifyFails = true }
        let message = await failure { _ = try await fixture.stager(target).loadValidatedStagedUpdate() }

        #expect(message.contains("code signature is invalid"), "\(message)")
        #expect(!FileManager.default.fileExists(atPath: fixture.metadataURL.path))
        #expect(!FileManager.default.fileExists(atPath: staged.appBundleURL.deletingLastPathComponent().path))
    }

    /// Cleanup deletes only inside update storage, so tampered metadata can't aim it anywhere else.
    @Test
    func metadataPointingOutsideUpdateStorageIsRefused() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))
        _ = try await fixture.stager(try fixture.target()).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)
        let victim = try fixture.makeApp(in: "Victim", version: "0.2.0")
        var metadata = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.metadataURL)) as? [String: Any])
        metadata["appBundleURL"] = victim.absoluteString
        try JSONSerialization.data(withJSONObject: metadata).write(to: fixture.metadataURL)
        let target = try fixture.target(folder: "Apps2")

        let message = await failure { _ = try await fixture.stager(target).loadValidatedStagedUpdate() }

        #expect(message.contains("outside Markneat's update storage"), "\(message)")
        // Nothing outside storage is deleted.
        #expect(FileManager.default.fileExists(atPath: victim.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.metadataURL.path))
    }

    // MARK: - Installing

    @Test
    func installingHandsEveryPathToTheHelperThenQuits() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))
        let staged = try await fixture.stager(target).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)
        let launches = Mutex<[(URL, [String])]>([])
        let quits = Mutex(0)
        let installer = DefaultAppUpdateInstaller(
            updatesDirectory: fixture.updates,
            target: target,
            commands: fixture.commands,
            processIdentifier: { 4242 },
            launchHelper: { script, arguments in launches.withLock { $0.append((script, arguments)) } },
            terminate: { quits.withLock { $0 += 1 } }
        )

        try await installer.installAndRelaunch(stagedUpdate: staged)

        let (script, arguments) = try #require(launches.withLock { $0.first })
        #expect(quits.withLock { $0 } == 1)
        #expect(arguments.count == 12)
        #expect(arguments[0] == "4242")
        #expect(arguments[1] == staged.appBundleURL.path)
        #expect(arguments[3] == target.bundleURL.standardizedFileURL.path)
        #expect(arguments[4].contains("/.Markneat.app.backup-"), "\(arguments[4])")
        #expect(arguments[6] == fixture.metadataURL.path)
        #expect(Array(arguments[9...11]) == ["/usr/bin/ditto", "/usr/bin/open", "3.0"])
        let text = try contents(of: script)
        #expect(text.contains("rollback \"Failed to copy staged app; restoring backup\""))
        // The metadata is quarantined during the swap.
        #expect(text.contains("mv \"$METADATA_FILE\" \"$QUARANTINED_METADATA_FILE\""))
        // Paths arrive as arguments, never in the script text.
        #expect(!text.contains(fixture.root.url.path))
    }

    @Test
    func anInstallWithoutItsStagedAppLaunchesNothing() async throws {
        let fixture = try StagingFixture()
        defer { fixture.cleanUp() }
        let target = try fixture.target()
        let zip = try fixture.download(extracting: try fixture.makeApp(in: "Built", version: "0.2.0"))
        let staged = try await fixture.stager(target).stageDownloadedUpdate(release: fixture.update("0.2.0"), downloadedZIPURL: zip)
        try FileManager.default.removeItem(at: staged.appBundleURL)
        let launched = Mutex(false)
        let installer = DefaultAppUpdateInstaller(
            updatesDirectory: fixture.updates,
            target: target,
            commands: fixture.commands,
            launchHelper: { _, _ in launched.withLock { $0 = true } },
            terminate: {}
        )

        let message = await failure { try await installer.installAndRelaunch(stagedUpdate: staged) }

        #expect(message.contains("no longer there"), "\(message)")
        #expect(!launched.withLock { $0 })
    }

    private func failure(_ body: () async throws -> Void) async -> String {
        do {
            try await body()
            return "no error"
        } catch {
            return error.localizedDescription
        }
    }
}

/// A temporary root holding fake apps, downloads, and the update storage under test.
private struct StagingFixture {
    let root: TemporaryFolder
    let commands = StubCommands()

    init() throws {
        root = try TemporaryFolder()
    }

    var updates: URL {
        root.url.appendingPathComponent("Updates", isDirectory: true)
    }

    var metadataURL: URL {
        updates.appendingPathComponent("staged-update.json")
    }

    func cleanUp() {
        root.cleanUp()
    }

    /// A `Markneat.app` with just enough Info.plist for `Bundle` to read.
    func makeApp(in folder: String, identifier: String = "com.afollestad.markneat", version: String) throws -> URL {
        let app = try root.folder(folder).appendingPathComponent("Markneat.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": identifier, "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    func target(version: String = "0.1.0", folder: String = "Applications") throws -> AppUpdateTarget {
        let installed = try makeApp(in: folder, version: version)
        return AppUpdateTarget(bundleURL: installed, bundleIdentifier: "com.afollestad.markneat", version: AppUpdateVersion(string: version))
    }

    /// A download whose "archive" `ditto` turns into `extracted`.
    func download(extracting extracted: URL) throws -> URL {
        let zip = try root.write("zip", to: "Download-\(UUID().uuidString)/Markneat.app.zip")
        commands.state.withLock { $0.extracts = extracted }
        return zip
    }

    func stager(_ target: AppUpdateTarget) -> DefaultAppUpdateStager {
        DefaultAppUpdateStager(updatesDirectory: updates, target: target, commands: commands, now: { Date(timeIntervalSince1970: 1_000) })
    }

    func update(_ version: String) -> AppUpdateRelease {
        stubRelease(version, servedFrom: "example.test", bytes: Data())
    }

    func stage(_ target: AppUpdateTarget, _ version: String, extracting app: URL) async throws {
        _ = try await stager(target).stageDownloadedUpdate(release: update(version), downloadedZIPURL: try download(extracting: app))
    }
}

/// Answers the tools staging and installing run: `ditto -x` copies `extracts` into its destination, `codesign -dv`
/// reports `updateTeam` for an app inside update storage and `"TEAM"` otherwise, with one authority, and verification
/// fails only when `verifyFails` is set.
private final class StubCommands: CommandRunning {
    struct Invocation {
        let tool: String
        let arguments: [String]
    }

    struct State {
        var invocations: [Invocation] = []
        var extracts: URL?
        var verifyFails = false
        var updateTeam = "TEAM"
    }

    let state = Mutex(State())

    var invocations: [Invocation] {
        state.withLock { $0.invocations }
    }

    func run(_ executable: URL, arguments: [String], currentDirectory: URL?, timeout: Duration) async throws -> CommandResult {
        let tool = executable.lastPathComponent
        let current = state.withLock { state in
            state.invocations.append(Invocation(tool: tool, arguments: arguments))
            return state
        }
        switch (tool, arguments.first) {
        case ("ditto", _):
            guard let extracts = current.extracts, let destination = arguments.last else {
                return CommandResult(exitCode: 1)
            }
            try FileManager.default.copyItem(at: extracts, to: URL(fileURLWithPath: destination).appendingPathComponent(extracts.lastPathComponent))
            return CommandResult(exitCode: 0)
        case ("codesign", "-dv"):
            let team = (arguments.last ?? "").contains("/Updates/") ? current.updateTeam : "TEAM"
            return CommandResult(exitCode: 0, standardError: Data("TeamIdentifier=\(team)\nAuthority=Developer ID Application: Test\n".utf8))
        case ("codesign", _), ("spctl", _):
            return CommandResult(exitCode: current.verifyFails ? 1 : 0)
        default:
            return CommandResult(exitCode: 0)
        }
    }
}
