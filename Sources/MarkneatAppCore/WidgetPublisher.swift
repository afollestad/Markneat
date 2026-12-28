import Foundation
import MarkneatKit
import MarkneatWidgetData

/// Writes `widgets.json` (`WidgetSnapshot`) as the workspaces, their recent and pinned notes, and those notes' summaries
/// change, `delay` after the first change, so a burst of them costs one write and one reload of every widget.
@MainActor
package final class WidgetPublisher {
    /// Most notes a list keeps; a large widget shows fewer.
    nonisolated static let noteLimit = 8
    static let delay = Duration.seconds(1)

    private unowned let services: AppServices
    private let file: WidgetSnapshotFile
    private let clock: any Clock<Duration>
    private let reload: @MainActor () -> Void
    /// Off the main thread: finding a folder workspace and its notes can wait on a slow volume.
    private let queue = DispatchQueue(label: "com.afollestad.markneat.widgets", qos: .utility)
    private var scheduled: Task<Void, Never>?
    private var publishing: Task<Void, Never>?
    private var isStarted = false
    /// Each publish's number, so one that finds its notes after a later one started writes nothing.
    private var generation = 0
    /// The snapshot's notes' summaries by real path, held and watched whether or not a row shows them.
    private var watched: [String: (summary: FileSummary, watch: SummaryWatch)] = [:]
    /// The folder workspaces' access, without which an iOS build can't read their notes' summaries.
    private var accesses: [FolderAccess] = []
    /// What the last publish wrote, whose lines stand in for notes not read yet: a launch into the background publishes
    /// before its reads end, and may be suspended before publishing again.
    private lazy var written: WidgetSnapshot? = file.load()

    init(services: AppServices, file: WidgetSnapshotFile, clock: any Clock<Duration>, reload: @escaping @MainActor () -> Void) {
        self.services = services
        self.file = file
        self.clock = clock
        self.reload = reload
    }

    package func start() {
        guard !isStarted else {
            return
        }
        isStarted = true
        schedule()
    }

    /// Writes what's waiting now rather than after `delay`, returning once the latest publish has written. `isDue`: whether
    /// something waits even so, as a change just made may not have scheduled its publish yet.
    func flush(isDue: Bool = false) async {
        if scheduled != nil || isDue && isStarted {
            scheduled?.cancel()
            scheduled = nil
            startPublishing()
        }
        await publishing?.value
    }

    /// Reads the listed notes again and writes what changed, returning once written: a monitor suspended in the
    /// background reports none of their changes.
    package func refresh() async {
        guard isStarted else {
            return
        }
        // A publish waiting finds the notes to read, as at a launch for this refresh.
        await flush()
        await services.summaries.check(Array(watched.keys))
        startPublishing()
        await publishing?.value
    }

    private func schedule() {
        guard isStarted, scheduled == nil else {
            return
        }
        scheduled = Task { [clock] in
            guard (try? await clock.sleep(for: Self.delay)) != nil, !Task.isCancelled else {
                return
            }
            scheduled = nil
            startPublishing()
        }
    }

    private func startPublishing() {
        publishing = Task { await publish() }
    }

    private func publish() async {
        generation += 1
        let current = generation
        let isRead = services.readAgain()
        let candidates = observing { candidates() }
        // Launched before the device's first unlock, it would empty the widgets; reading the stores publishes again.
        guard isRead else {
            return
        }
        let found = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: candidates.compactMap(Self.find))
            }
        }
        guard current == generation else {
            return
        }
        watch(found)
        let before = Dictionary((written?.workspaces ?? []).map { ($0.id, $0.recent + $0.pinned) }) { first, _ in first }
        let snapshot = observing {
            WidgetSnapshot(
                workspaces: found.map { workspace in
                    let before = before[workspace.key] ?? []
                    return WidgetWorkspace(
                        id: workspace.key,
                        name: workspace.name,
                        recent: notes(workspace.recent, before: before),
                        pinned: notes(workspace.pinned, before: before)
                    )
                },
                lastUsed: WorkspaceStateStore.key(for: .internal(services.workspaces.lastUsedID))
            )
        }
        if (try? file.save(snapshot)) == true {
            reload()
        }
        written = snapshot
    }

    /// `read`'s result, publishing again once anything it read changes.
    private func observing<Value>(_ read: () -> Value) -> Value {
        withObservationTracking(read) { [weak self] in
            Task { @MainActor in self?.schedule() }
        }
    }

    private func candidates() -> [Candidate] {
        let iCloud = services.workspaces.workspaces.map { workspace in
            (WorkspaceRef.internal(workspace.id), Candidate.Root.directory(services.workspaces.directory(for: workspace.id)))
        }
        let folders = services.recents.folders.map { location in
            (WorkspaceRef.folder(location), Candidate.Root.folder(location))
        }
        return (iCloud + folders).map { workspace, root in
            let state = services.workspaceState.state(for: workspace)
            return Candidate(
                key: WorkspaceStateStore.key(for: workspace),
                name: services.name(of: workspace),
                root: root,
                recent: state.recentFiles,
                pinned: state.pinnedFiles.sorted(by: WorkspaceViewState.pinnedOrder)
            )
        }
    }

    private func watch(_ found: [Found]) {
        accesses = found.compactMap(\.access)
        let paths = Set(found.flatMap { $0.recent + $0.pinned }.map(\.realPath))
        for (path, kept) in watched where !paths.contains(path) {
            kept.watch.end()
            watched[path] = nil
        }
        for path in paths where watched[path] == nil {
            let summary = services.summaries.summary(forFileAt: path)
            watched[path] = (summary, services.summaries.beginWatching(summary))
        }
    }

    private func notes(_ found: [Found.Note], before: [WidgetNote]) -> [WidgetNote] {
        found.map { note in
            let line: String? = switch watched[note.realPath]?.summary.state {
            case .text(let line): line
            case .pending, .loading: before.first { $0.path == note.path }?.summary
            default: nil
            }
            return WidgetNote(path: note.path, name: (note.path as NSString).lastPathComponent, summary: line)
        }
    }

    /// `candidate` with only the notes still there, or `nil` for a folder that's gone.
    private nonisolated static func find(_ candidate: Candidate) -> Found? {
        let root: URL
        var access: FolderAccess?
        switch candidate.root {
        case .directory(let url?):
            root = url
        case .directory(nil):
            return nil
        case .folder(let location):
            // Not mounted for a widget: a server out of reach would hold every publish after this one.
            guard let opened = location.open(mounting: false) else {
                return nil
            }
            root = opened.location.url
            access = opened.access
        }
        let notes = { (paths: [String]) in
            Array(paths.lazy.compactMap { path -> Found.Note? in
                let url = root.appendingPathComponent(path)
                guard MarkdownFileTypes.isMarkdownFile(at: url) else {
                    return nil
                }
                return Found.Note(path: path, realPath: FileTreeLister.realPath(of: url))
            }.prefix(noteLimit))
        }
        return Found(key: candidate.key, name: candidate.name, access: access, recent: notes(candidate.recent), pinned: notes(candidate.pinned))
    }
}

/// A workspace the snapshot may list, as the stores have it.
private struct Candidate: Sendable {
    enum Root: Sendable {
        /// An iCloud workspace's folder, `nil` while it has none.
        case directory(URL?)
        case folder(FolderLocation)
    }

    let key: String
    let name: String
    let root: Root
    let recent: [String]
    let pinned: [String]
}

/// A `Candidate` found on disk.
private struct Found: Sendable {
    struct Note: Sendable {
        let path: String
        let realPath: String
    }

    let key: String
    let name: String
    let access: FolderAccess?
    let recent: [Note]
    let pinned: [Note]
}
