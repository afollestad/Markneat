import Foundation
import Observation

@testable import MarkneatKit

/// One Mac in a sync test: its own workspaces, settings, and sync state over a temporary profile, and a transport to the
/// shared `SyncTestCloud`. The change monitor (unless one is given) and the local-change delay are off, so `sync()` stands
/// in for a change being noticed.
@MainActor
final class SyncTestMac {
    let name: String
    let profile: AppStorageProfile
    private(set) var registry: InternalWorkspaceRegistry
    let settings: SettingsStore
    private(set) var notesLock: NotesLockStore
    let host = TestSyncHost()
    private(set) var cloud: SyncTestCloud
    private(set) var transport: SyncTestTransport
    /// The shared database, on a Mac of a `SyncTestServer`'s.
    private(set) var sharedTransport: SyncTestSharedTransport?
    /// The shared databases this Mac reached before it last restarted.
    private(set) var earlierSharedTransports: [SyncTestSharedTransport] = []
    private(set) var sync: WorkspaceSync!
    /// How far this Mac's clock runs ahead of the true time, the server's.
    var clockOffset: TimeInterval = 0
    /// The Welcome templates releases wrote, as this Mac's build knows them.
    let welcomeTemplates: [String]
    /// The login account's name (`WorkspaceSync.personName`).
    let personName: String?
    private let monitorFactory: WorkspaceChangeMonitorFactory?
    private let keys: NoteKeyring?
    /// Told of each rewrite a test has Markneat make here (`LinkFollower`, `AssetAwareMover`), until it restarts.
    private(set) var rewrites: RewriteExpectations

    init(
        cloud: SyncTestCloud,
        name: String,
        server: SyncTestServer? = nil,
        welcomeTemplates: [String] = WelcomeTemplate.versions,
        personName: String? = nil,
        monitorFactory: WorkspaceChangeMonitorFactory? = nil,
        keys: NoteKeyring? = nil
    ) {
        self.keys = keys
        rewrites = RewriteExpectations(keys: keys)
        self.name = name
        self.monitorFactory = monitorFactory
        self.personName = personName
        self.cloud = cloud
        self.welcomeTemplates = welcomeTemplates
        profile = .test()
        registry = InternalWorkspaceRegistry(profile: profile)
        settings = SettingsStore(preferences: profile.preferences)
        notesLock = NotesLockStore(fileURL: profile.notesLockURL)
        transport = SyncTestTransport(cloud: cloud, staging: profile.syncDirectory.appendingPathComponent("Staging/Incoming", isDirectory: true))
        let sharedStaging = profile.syncDirectory.appendingPathComponent("Staging/Shared", isDirectory: true)
        sharedTransport = server.map { SyncTestSharedTransport(server: $0, home: cloud, staging: sharedStaging) }
        sync = makeSync()
        host.registry = registry
    }

    private func makeSync() -> WorkspaceSync {
        WorkspaceSync(
            registry: registry,
            settings: settings,
            notesLock: notesLock,
            host: host,
            transport: transport,
            directory: profile.syncDirectory,
            trash: profile.trash,
            deviceName: name,
            personName: personName,
            monitorFactory: monitorFactory,
            now: { [unowned self] in cloud.now().addingTimeInterval(clockOffset) },
            sleep: { _ in throw CancellationError() },
            welcomeTemplates: welcomeTemplates,
            sharedTransport: sharedTransport,
            rewrites: rewrites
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
    /// `configuring` and `configuringShared` set up the new transports before they start, as to fail a first fetch.
    func restart(configuring: (SyncTestTransport) -> Void = { _ in }, configuringShared: (SyncTestSharedTransport) -> Void = { _ in }) async {
        sync.stop()
        registry = InternalWorkspaceRegistry(profile: profile)
        notesLock = NotesLockStore(fileURL: profile.notesLockURL)
        host.registry = registry
        transport = SyncTestTransport(cloud: cloud, staging: transport.staging)
        earlierSharedTransports += sharedTransport.map { [$0] } ?? []
        sharedTransport = sharedTransport.map { SyncTestSharedTransport(server: $0.server, home: cloud, staging: $0.staging) }
        configuring(transport)
        sharedTransport.map(configuringShared)
        rewrites = RewriteExpectations(keys: keys)
        sync = makeSync()
        await sync.start()
    }

    /// Ends Markneat with no chance to write anything, as a crash or iOS ending it does, and opens it again.
    func crash() async throws {
        let (directory, fileManager) = (profile.syncDirectory, FileManager.default)
        let kept = directory.deletingLastPathComponent().appendingPathComponent("Kept")
        try fileManager.copyItem(at: directory, to: kept)
        sync.stop()
        try fileManager.removeItem(at: directory)
        try fileManager.moveItem(at: kept, to: directory)
        await restart()
    }

    /// Quits, signs in to `cloud`'s account in place of this one, and opens Markneat again, which waits for a choice.
    func switchAccount(to cloud: SyncTestCloud) async {
        self.cloud = cloud
        await restart()
    }

    func cleanUp() {
        sync.stop()
        profile.cleanUp()
    }

    /// Accepts the note `root` names in its owner's database, `owner`'s, putting it in `workspace`.
    func accept(_ root: SyncRecordID, of owner: SyncTestCloud, into workspace: WorkspaceID) {
        guard case .workspace(let zone) = root.zone else {
            return
        }
        sync.shared?.place(SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: zone), name: root.name), in: workspace)
    }

    /// Shares the synced note `root` from this Mac, as `WorkspaceSync.shareNote` does once it's sent; `nil` as
    /// `SyncTestCloud.share`.
    func share(_ root: SyncRecordID, editor: String? = nil) async -> String? {
        if let workspace = root.zone.workspace {
            _ = await sync.linksToShare(of: root, in: folder(workspace), keys: keys, sharing: .begins)
        }
        let name = sync.store?.newShareName(of: root)
        if let name {
            sync.store?.noteSharing(root, as: name)
        }
        return cloud.share(root, editor: editor, as: name)
    }

    /// The paths of the shared notes' files in `workspace`.
    func claimedPaths(in workspace: WorkspaceID = .notes) -> Set<String> {
        Set((sync.shared?.claims(in: workspace) ?? [:]).values.map(\.path))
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
    /// Runs as sync asks for unsaved edits.
    var beforeAnswering: (() -> Void)?
    var refusesRelease = false
    /// Whether letting go of a workspace waits for `finishRelease()`, so a test can act while it's under way.
    var holdsRelease = false
    private(set) var releaseWaiter: CheckedContinuation<Void, Never>?
    private(set) var removed: [WorkspaceID] = []
    private(set) var renamed: [WorkspaceID] = []

    func hasUnsavedEdits(at url: URL) -> Bool {
        beforeAnswering?()
        return unsaved.contains(url.standardizedFileURL.path)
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

    func workspaceRenamed(_ id: WorkspaceID, from old: URL) {
        renamed.append(id)
    }

    /// The app's pinned notes, by workspace, which sync's changes write to.
    var pins: [WorkspaceID: Set<String>] = [:]

    func pinnedPaths(in id: WorkspaceID) -> Set<String>? {
        pins[id] ?? []
    }

    func pinnedPathsChanged(_ paths: Set<String>, in id: WorkspaceID) {
        pins[id] = paths
    }

    /// The files heard to have moved, as `old > new`, `new` after its workspace where that's another.
    private(set) var moved: [String] = []

    func fileMoved(from old: String, in source: WorkspaceID, to new: String, in destination: WorkspaceID) {
        moved.append(old + " > " + (source == destination ? "" : destination.rawValue + ":") + new)
    }

    private(set) var locked: [String] = []

    func noteLocked(at path: String, in id: WorkspaceID) {
        locked.append(path)
    }

    private(set) var heard: [[WorkspaceFileEvent]] = []

    func filesChanged(_ events: [WorkspaceFileEvent]) {
        heard.append(events)
    }
}

extension WorkspaceSync {
    /// Shares the note at `path` as the share sheet does once the person picks whom to share it with.
    func shareNote<Shared>(
        at path: String,
        in workspace: WorkspaceID,
        unsavedNotes: [URL],
        rewrites: RewriteExpectations?,
        leftOut: @MainActor ([String]) -> Void = { _ in },
        through share: (ShareableNote) async throws -> Shared
    ) async throws -> Shared {
        guard let note = await noteToShare(at: path, in: workspace) else {
            throw CloudKitShareError.notSynced
        }
        return try await shareNote(note, unsavedNotes: unsavedNotes, rewrites: rewrites, leftOut: leftOut, through: share)
    }
}
