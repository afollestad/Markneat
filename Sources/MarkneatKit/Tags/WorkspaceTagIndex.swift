import Foundation
import Observation

/// One Markdown file's tags, which its row observes alone (`WorkspaceTagIndex.tags(for:)`).
@MainActor
@Observable
public final class FileTags {
    public internal(set) var tags: [String]

    init(tags: [String]) {
        self.tags = tags
    }
}

/// A tag the workspace's files carry.
public struct TagCount: Sendable, Hashable, Identifiable {
    /// `FrontMatterFields.tagKey(_:)`.
    public let key: String
    /// As the first file in Finder's order spells it.
    public let name: String
    public let count: Int

    public init(key: String, name: String, count: Int) {
        self.key = key
        self.name = name
        self.count = count
    }

    public var id: String { key }
}

/// A workspace's tags, from each Markdown file's front matter: read once in the background (`WorkspaceTagIndex+Scan.swift`),
/// kept across launches (`TagIndexStore`), and read again only for files `stat` says changed. Files are named by their
/// paths from the workspace's root, as `WorkspaceFileIndex` lists them, not real paths.
@MainActor
@Observable
public final class WorkspaceTagIndex {
    /// The longest results wait for the main actor while a scan runs.
    static let batchDelay = Duration.milliseconds(100)
    /// How long a change waits for others to write with it.
    static let saveDelay = Duration.seconds(5)

    struct Entry: Equatable {
        /// `nil` when the tags came from an editor: its release reads the disk again.
        var stamp: SummaryStamp?
        var tags: [String]
        /// `tags`' keys.
        var keys: Set<String>

        init(stamp: SummaryStamp?, tags: [String]) {
            self.stamp = stamp
            self.tags = tags
            keys = Set(tags.map(FrontMatterFields.tagKey))
        }
    }

    /// Every tag, by name.
    public private(set) var catalog: [TagCount] = []
    /// Bumped whenever a file's tags change, or the order of the files carrying any.
    public private(set) var revision = 0
    /// Whether every file has been checked since the first `reconcile(with:)`.
    public private(set) var isComplete = false

    /// Called with the files checks find locked since they were last read, and those gone, both by path from the root.
    @ObservationIgnored public var textWent: ((_ locked: [String], _ gone: [String]) -> Void)?

    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private let store: TagIndexStore?
    @ObservationIgnored let scan: TagScan
    /// Apart from the scan's queue, so a write never waits behind a read stuck on a slow volume.
    @ObservationIgnored private let saving = DispatchQueue(label: "com.afollestad.markneat.tags.saving", qos: .utility)
    /// By path from the root.
    @ObservationIgnored var entries: [String: Entry] = [:]
    /// The workspace's Markdown files in Finder's order, as the last `reconcile(with:)` or the store listed them.
    @ObservationIgnored private var files: [String] = []
    @ObservationIgnored private var listed: Set<String> = []
    /// Files whose tags an editor reports (`setLiveTags(_:for:)`), which reads of the disk leave alone.
    @ObservationIgnored private(set) var liveFiles: Set<String> = []
    @ObservationIgnored private var hasReconciled = false
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Whether `load()` has finished.
    @ObservationIgnored private var isLoaded = false
    /// The index a `reconcile(with:)` named before `load()` finished, which reconciles once it has.
    @ObservationIgnored private var waitingIndex: WorkspaceFileIndex?
    @ObservationIgnored private var live: [String: WeakTags] = [:]
    @ObservationIgnored private var sweepsLiveAt = 64
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var needsSave = false
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    /// Indexes the workspace at `root`, keeping its tags at `storeURL` (`AppStorageProfile.tagIndexURL(for:)`).
    public convenience init(root: URL, storeURL: URL, clock: any Clock<Duration>) {
        self.init(root: root, store: TagIndexStore(url: storeURL), clock: clock, reading: FrontMatterHead.read)
    }

    init(root: URL, store: TagIndexStore?, clock: any Clock<Duration>, reading read: @escaping TagScan.Reader) {
        self.clock = clock
        self.store = store
        scan = TagScan(root: root, reading: read)
    }

    deinit {
        // The scan's queue holds it, and would read every waiting file for no one.
        scan.stop()
    }

    // MARK: - Reading

    /// `path`'s tags, checked sooner while they're waiting to be.
    public func tags(for path: String) -> FileTags {
        if let tags = live[path]?.tags {
            return tags
        }
        let tags = FileTags(tags: entries[path]?.tags ?? [])
        live[path] = WeakTags(tags: tags)
        if live.count >= sweepsLiveAt {
            live = live.filter { $0.value.tags != nil }
            sweepsLiveAt = max(64, live.count * 2)
        }
        scan.prioritize([path])
        return tags
    }

    /// The tags a filter offers, by name: the workspace's, and any of `filters` no note carries now, counting none.
    public func catalog(including filters: [String]) -> [TagCount] {
        let shown = Set(catalog.map(\.key))
        let missing = filters.filter { !shown.contains(FrontMatterFields.tagKey($0)) }
            .map { TagCount(key: FrontMatterFields.tagKey($0), name: $0, count: 0) }
        return (catalog + missing).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The workspace's files that carry every tag in `keys` (`FrontMatterFields.tagKey(_:)`), in the order they're listed.
    public func matchingFiles(_ keys: Set<String>) -> [String] {
        matchingFiles(keys, in: files)
    }

    /// Those of `files` that carry every tag in `keys` (`FrontMatterFields.tagKey(_:)`), in their order.
    func matchingFiles(_ keys: Set<String>, in files: [String]) -> [String] {
        files.filter { path in
            keys.isSubset(of: entries[path]?.keys ?? [])
        }
    }

    // MARK: - Keeping current

    /// Reads what the last launch kept, so rows show tags at once and the first `reconcile(with:)`, which waits for it,
    /// reads only files that changed since. Returns once a call before it has too.
    public func load() async {
        guard let store else {
            return
        }
        loading = loading ?? Task.immediate { await load(from: store) }
        await loading?.value
    }

    private func load(from store: TagIndexStore) async {
        let kept = await withCheckedContinuation { continuation in
            // Ahead of the rows, which wait for it.
            saving.async(qos: .userInitiated, flags: .enforceQoS) {
                continuation.resume(returning: store.load())
            }
        }
        files = kept.map(\.path)
        listed = Set(files)
        for file in kept {
            entries[file.path] = Entry(stamp: file.stamp, tags: file.tags)
        }
        isLoaded = true
        tagsChanged(kept.filter { !$0.tags.isEmpty }.map(\.path))
        if let index = waitingIndex {
            waitingIndex = nil
            reconcile(with: index)
        }
    }

    /// Takes `index`'s files as the workspace's: checks every file the first time, then only those it newly lists, and
    /// forgets those it no longer does.
    public func reconcile(with index: WorkspaceFileIndex) {
        guard isLoaded || store == nil else {
            waitingIndex = index
            return
        }
        let isFirst = !hasReconciled
        hasReconciled = true
        let taggedOrder = { [self] in files.filter { entries[$0]?.tags.isEmpty == false } }
        let taggedBefore = taggedOrder()
        let added = index.files.filter { isFirst || !listed.contains($0) }
        files = index.files
        listed = Set(files)
        let gone = entries.keys.filter { !listed.contains($0) }
        let tagged = gone.filter { entries[$0]?.tags.isEmpty == false }
        for path in gone {
            entries[path] = nil
        }
        liveFiles.formIntersection(listed)
        if !gone.isEmpty {
            keptChanged()
            textWent?([], gone)
        }
        tagsChanged(tagged)
        // As a file Markneat renamed (`itemMoved(from:to:)`) takes its place in Finder's order.
        if tagged.isEmpty, taggedOrder() != taggedBefore {
            revision += 1
        }
        check(added)
        if isFirst, added.isEmpty {
            isComplete = true
        }
    }

    /// A window's batch of change events: checks the listed files it names, or that are in folders it names.
    public func filesChanged(_ events: [WorkspaceFileEvent], in index: WorkspaceFileIndex) {
        guard hasReconciled else {
            return
        }
        if events.contains(where: { !$0.flags.isDisjoint(with: [.mustRescan, .rootChanged]) }) {
            check(files)
            return
        }
        let changed = Set(events.compactMap { index.relativePath(of: $0.path) }.filter { !$0.isEmpty })
        guard !changed.isEmpty else {
            return
        }
        // Matched by each file's folders: a checkout's thousands of events times every file would hold the main thread.
        check(files.filter { path in
            var current = Substring(path)
            while !current.isEmpty {
                if changed.contains(String(current)) {
                    return true
                }
                current = current[..<(current.lastIndex(of: "/") ?? current.startIndex)]
            }
            return false
        })
    }

    /// Carries the tags of `old`, a file or folder, to `new`, as Markneat moves or renames it. A file not yet read is left
    /// to the move's change events (`filesChanged(_:in:)`), which every batch must reach.
    public func itemMoved(from old: String, to new: String) {
        guard old != new else {
            return
        }
        let moves = { (path: String) -> String? in
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : nil
        }
        files = files.map { moves($0) ?? $0 }
        listed = Set(files)
        // Ahead of the return below: a file an editor holds may have no entry yet.
        liveFiles = Set(liveFiles.map { moves($0) ?? $0 })
        let moved = entries.keys.compactMap { path in moves(path).map { (from: path, to: $0) } }
        guard !moved.isEmpty else {
            return
        }
        let carried = moved.map { (move: $0, entry: entries.removeValue(forKey: $0.from)) }
        for (move, entry) in carried {
            entries[move.to] = entry
        }
        keptChanged()
        // Both ends: a row may still show the old path.
        tagsChanged(carried.filter { $0.entry?.tags.isEmpty == false }.flatMap { [$0.move.from, $0.move.to] })
    }

    /// Forgets `path`, a file or folder, and what's inside it, as Markneat moves it out of the workspace, ahead of its
    /// change events.
    public func itemRemoved(_ path: String) {
        let isWithin = { (item: String) in item == path || item.hasPrefix(path + "/") }
        files.removeAll(where: isWithin)
        listed = Set(files)
        liveFiles = liveFiles.filter { !isWithin($0) }
        let gone = entries.keys.filter(isWithin)
        guard !gone.isEmpty else {
            return
        }
        let tagged = gone.filter { entries[$0]?.tags.isEmpty == false }
        for path in gone {
            entries[path] = nil
        }
        keptChanged()
        tagsChanged(tagged)
    }

    /// Lists and checks `paths` again, files Markneat brought back after `itemRemoved(_:)`.
    public func itemsCameBack(_ paths: [String]) {
        let back = paths.filter { !listed.contains($0) }
        guard !back.isEmpty else {
            return
        }
        // As `WorkspaceFileIndex` sorts them.
        files = (files + back).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        listed = Set(files)
        check(back)
    }

    /// Reads `paths` again, ahead of their change events.
    public func recheck(_ paths: [String]) {
        check(paths.filter(listed.contains))
    }

    /// `tags` from `path`'s editor as they change. The disk lags the editor, so its reads of `path` are ignored until the
    /// editor passes nil, once its last save is done; any call with tags holds the file until then.
    public func setLiveTags(_ tags: [String]?, for path: String) {
        guard let tags else {
            if liveFiles.remove(path) != nil {
                check([path])
            }
            return
        }
        guard listed.contains(path) else {
            return
        }
        liveFiles.insert(path)
        guard entries[path]?.tags ?? [] != tags else {
            return
        }
        if entries[path]?.stamp != nil {
            // Those kept on disk go, or they'd outlast the note's lock.
            keptChanged()
        }
        entries[path] = Entry(stamp: nil, tags: tags)
        tagsChanged([path])
    }

    /// The notes at `paths` were locked: they have no tags from now, open or not.
    public func notesLocked(_ paths: [String]) {
        liveFiles.subtract(paths)
        let tagged = paths.filter { listed.contains($0) && entries[$0]?.tags.isEmpty == false }
        if !tagged.isEmpty {
            tagged.forEach { entries[$0] = Entry(stamp: nil, tags: []) }
            keptChanged()
            tagsChanged(tagged)
        }
        recheck(paths)
    }

    /// Stops the scan, keeping what it read so far for `flush()`.
    public func stop() {
        scan.stop()
        drain()
        ticker?.cancel()
        ticker = nil
        resumeIdleWaiters()
    }

    /// Writes what's changed now, returning once it and any write before it are on disk.
    public func flush() async {
        saveTask?.cancel()
        saveTask = nil
        await withCheckedContinuation { continuation in
            if needsSave {
                save { continuation.resume() }
            } else {
                saving.async { continuation.resume() }
            }
        }
    }

    /// Returns once no check is waiting or under way.
    func settled() async {
        drain()
        guard ticker != nil else {
            return
        }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    // MARK: - Checks

    func check(_ paths: [String]) {
        guard !paths.isEmpty else {
            return
        }
        // Rows on show first: `prioritize(_:)` misses those shown before their files were waiting.
        let shown = live.compactMap { $0.value.tags == nil ? nil : $0.key }
        scan.check(paths.map { ($0, entries[$0]?.stamp) }, first: shown) { [weak self] in
            Task { @MainActor in self?.drain() }
        }
        guard ticker == nil else {
            return
        }
        ticker = Task { [weak self, clock] in
            while (try? await clock.sleep(for: Self.batchDelay)) != nil {
                guard let self, !Task.isCancelled else {
                    return
                }
                drain()
            }
        }
    }

    /// Takes the scan's results.
    private func drain() {
        let (results, isIdle) = scan.drain()
        var changed: [String] = []
        var (locked, gone): ([String], [String]) = ([], [])
        for (path, read) in results where !liveFiles.contains(path) {
            let old = entries[path]
            switch read {
            case .unchanged, .unreadable:
                continue
            case .gone:
                guard old != nil else {
                    continue
                }
                entries[path] = nil
                gone.append(path)
            case .read(let stamp, let tags):
                entries[path] = Entry(stamp: stamp, tags: tags)
            case .locked(let stamp):
                entries[path] = Entry(stamp: stamp, tags: [])
                locked.append(path)
            }
            if old?.tags ?? [] != entries[path]?.tags ?? [] {
                changed.append(path)
            }
            keptChanged()
        }
        tagsChanged(changed)
        if !locked.isEmpty || !gone.isEmpty {
            textWent?(locked, gone)
        }
        guard isIdle, ticker != nil else {
            return
        }
        ticker?.cancel()
        ticker = nil
        if hasReconciled {
            isComplete = true
        }
        resumeIdleWaiters()
    }

    private func resumeIdleWaiters() {
        let waiters = idleWaiters
        idleWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Shows the tags of `paths` as they now are.
    private func tagsChanged(_ paths: [String]) {
        guard !paths.isEmpty else {
            return
        }
        for path in paths {
            let tags = entries[path]?.tags ?? []
            if let shown = live[path]?.tags, shown.tags != tags {
                shown.tags = tags
            }
        }
        revision += 1
        var counts: [String: (name: String, count: Int)] = [:]
        for path in files {
            for tag in entries[path]?.tags ?? [] {
                counts[FrontMatterFields.tagKey(tag), default: (tag, 0)].count += 1
            }
        }
        let catalog = counts.map { TagCount(key: $0.key, name: $0.value.name, count: $0.value.count) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if catalog != self.catalog {
            self.catalog = catalog
        }
    }

    // MARK: - Saving

    /// Something kept changed: writes it soon.
    func keptChanged() {
        needsSave = true
        guard store != nil, saveTask == nil else {
            return
        }
        saveTask = Task { [weak self, clock] in
            guard (try? await clock.sleep(for: Self.saveDelay)) != nil, let self, !Task.isCancelled else {
                return
            }
            saveTask = nil
            save()
        }
    }

    private func save(then done: (@Sendable () -> Void)? = nil) {
        needsSave = false
        guard let store else {
            done?()
            return
        }
        // Files whose tags came from an editor are left to read again.
        let kept = files.compactMap { path in
            entries[path].flatMap { entry in entry.stamp.map { TagIndexStore.Kept(path: path, stamp: $0, tags: entry.tags) } }
        }
        saving.async {
            store.save(kept)
            done?()
        }
    }
}

private struct WeakTags {
    weak var tags: FileTags?
}
