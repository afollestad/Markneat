import Foundation
import Observation

@testable import MarkneatKit

/// One Mac in a sync test: its own workspaces, settings, and sync state over a temporary profile, and a transport to the
/// shared `SyncTestCloud`. FSEvents and the local-change delay are off, so `sync()` stands in for a change being noticed.
@MainActor
final class SyncTestMac {
    let name: String
    let profile: AppStorageProfile
    private(set) var registry: InternalWorkspaceRegistry
    let settings: SettingsStore
    let host = TestSyncHost()
    let cloud: SyncTestCloud
    private(set) var transport: SyncTestTransport
    private(set) var sync: WorkspaceSync!
    /// How far this Mac's clock runs ahead of the true time, the server's.
    var clockOffset: TimeInterval = 0
    /// The Welcome templates releases wrote, as this Mac's build knows them.
    let welcomeTemplates: [String]

    init(cloud: SyncTestCloud, name: String, welcomeTemplates: [String] = WelcomeTemplate.versions) {
        self.name = name
        self.cloud = cloud
        self.welcomeTemplates = welcomeTemplates
        profile = .test()
        registry = InternalWorkspaceRegistry(profile: profile)
        settings = SettingsStore(preferences: profile.preferences)
        transport = SyncTestTransport(cloud: cloud, staging: profile.syncDirectory.appendingPathComponent("Staging/Incoming", isDirectory: true))
        sync = makeSync()
        host.registry = registry
    }

    private func makeSync() -> WorkspaceSync {
        WorkspaceSync(
            registry: registry,
            settings: settings,
            host: host,
            transport: transport,
            directory: profile.syncDirectory,
            trash: profile.trash,
            macName: name,
            monitorFactory: nil,
            now: { [unowned self] in cloud.now().addingTimeInterval(clockOffset) },
            sleep: { _ in throw CancellationError() },
            welcomeTemplates: welcomeTemplates
        )
    }

    func start() async {
        await sync.start()
    }

    /// Compares every workspace, as FSEvents would once a change lands, and syncs.
    func sync() async {
        for workspace in registry.workspaces {
            await sync.reconcile(workspace.id)
        }
        await sync.syncNow()
    }

    /// Quits Markneat and opens it again: what sync and the registry saved survives, and its transport's queue doesn't.
    /// `configuring` sets up the new transport before it starts, as to fail its first fetch.
    func restart(configuring: (SyncTestTransport) -> Void = { _ in }) async {
        sync.stop()
        registry = InternalWorkspaceRegistry(profile: profile)
        host.registry = registry
        transport = SyncTestTransport(cloud: cloud, staging: transport.staging)
        configuring(transport)
        sync = makeSync()
        await sync.start()
    }

    func cleanUp() {
        sync.stop()
        profile.cleanUp()
    }

    func folder(_ workspace: WorkspaceID = .notes) -> URL {
        registry.directory(for: workspace)!
    }

    @discardableResult
    func write(_ text: String, _ path: String, in workspace: WorkspaceID = .notes) throws -> URL {
        let url = folder(workspace).appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Moves an item in the workspace's folder, as Finder would.
    func move(_ path: String, to destination: String, in workspace: WorkspaceID = .notes) throws {
        let folder = folder(workspace)
        try FileManager.default.moveItem(at: folder.appendingPathComponent(path), to: folder.appendingPathComponent(destination))
    }

    func read(_ path: String, in workspace: WorkspaceID = .notes) -> String? {
        (try? Data(contentsOf: folder(workspace).appendingPathComponent(path))).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    /// Every file in the workspace, by path, as text.
    func files(in workspace: WorkspaceID = .notes) -> [String: String] {
        var files: [String: String] = [:]
        for item in WorkspaceScanner.scan(folder(workspace), known: [:]) ?? [] where !item.isFolder {
            files[item.path] = read(item.path, in: workspace)
        }
        return files
    }

    func folders(in workspace: WorkspaceID = .notes) -> Set<String> {
        Set((WorkspaceScanner.scan(folder(workspace), known: [:]) ?? []).filter(\.isFolder).map(\.path))
    }

    /// The names of what this Mac moved to the Trash.
    var trashed: [String] {
        let trash = profile.applicationSupportDirectory.appendingPathComponent("Trash")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) ?? []
        // `DirectoryTrash` prefixes each with a UUID and a dash.
        return names.map { String($0.dropFirst(37)) }.sorted()
    }
}

/// The app's side of sync, recorded.
@MainActor
@Observable
final class TestSyncHost: WorkspaceSyncHost {
    @ObservationIgnored weak var registry: InternalWorkspaceRegistry?
    /// Files open with edits not yet saved, by path.
    var unsaved: Set<String> = []
    var refusesRelease = false
    /// Whether letting go of a workspace waits for `finishRelease()`, so a test can act while it's under way.
    var holdsRelease = false
    private(set) var releaseWaiter: CheckedContinuation<Void, Never>?
    private(set) var removed: [WorkspaceID] = []
    private(set) var renamed: [WorkspaceID] = []

    func hasUnsavedEdits(at url: URL) -> Bool {
        unsaved.contains(url.standardizedFileURL.path)
    }

    func releaseWorkspace(_ id: WorkspaceID) async -> Bool {
        if holdsRelease {
            await withCheckedContinuation { releaseWaiter = $0 }
        }
        return !refusesRelease
    }

    func finishRelease() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func workspaceRemoved(_ id: WorkspaceID) {
        removed.append(id)
    }

    func workspaceRenamed(_ id: WorkspaceID) {
        renamed.append(id)
    }
}
