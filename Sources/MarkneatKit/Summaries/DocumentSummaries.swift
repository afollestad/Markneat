import Foundation
import Synchronization

/// The sidebar's one-line summaries of Markdown files, for every window and the widgets: read only for files they show,
/// kept by real path, the model's across launches too (`SummaryStore`), and read again once a changed file has gone
/// `quietPeriod` without another change.
///
/// A row shows what's kept at once, without touching the disk, then a check reads the file again only if `stat` says
/// it changed. Checks run one at a time on a dispatch queue (`Sources/MarkneatKit/AGENTS.md`), files not yet read first.
/// A read whose model text is new queues a model run (`DocumentSummaries+Model.swift`).
@MainActor
public final class DocumentSummaries {
    typealias Reader = @Sendable (_ path: String, _ known: SummaryStamp?, _ budget: Int) -> SummaryRead

    /// Most files kept; the least recently shown go first.
    static let capacity = 2_000

    struct Entry {
        /// `nil` when the text must be read again whatever `stat` says.
        var stamp: SummaryStamp?
        var excerpt: String?
        /// The model text's, `nil` when the excerpt says it all.
        var digest: String?
        var model = ModelState.none
        /// The model's line for `digest`, or while `.pending`, the line shown meanwhile.
        var summary: String?
        var tasks = TaskProgress.none
        var lastUsed: Int
        /// Trashes not yet put back, a note's and then its folder's, say: kept in memory only, for Put Back, until a
        /// check finds the file again.
        var trashes = 0
    }

    enum ModelState {
        case none
        /// Queued or running.
        case pending
        case done
        case declined
        /// The model couldn't run; tried again when the file is next checked with it available, or as a hold ends.
        case provisional
    }

    /// A model run under way: its text, queued again after a rate limit, and its number.
    struct Run {
        let digest: String
        let text: String
        let id: Int
    }

    let clock: any Clock<Duration>
    let summarizer: any DocumentSummarizer
    let modelTimeout: Duration
    private let quietPeriod: Duration
    private let read: Reader
    private let queue = DispatchQueue(label: "com.afollestad.markneat.summaries", qos: .utility)
    let store: SummaryStore?
    /// Apart from `queue`, so a write never waits behind a read stuck on a slow volume.
    let saving = DispatchQueue(label: "com.afollestad.markneat.summaries.saving", qos: .utility)
    var entries: [String: Entry] = [:]
    /// What the last launch kept, by `SummaryStore.key(of:)`, of files no row has asked for yet.
    var kept: [String: SummaryStore.Kept]
    var saveTask: Task<Void, Never>?
    var needsSave = false
    private var useCount = 0
    /// Weak, so a row's summary lives only while a row holds it, and two rows of one file share it.
    var live: [String: WeakSummary] = [:]
    private var sweepsLiveAt = 64
    var watchers: [String: Int] = [:]
    /// What open editors count, by real path, which reads of the disk leave alone (`DocumentSummaries+Live.swift`).
    var liveTasks: [String: TaskProgress] = [:]
    /// Files to check, most recently asked for last.
    private var requests: [String] = []
    private var isReading = false
    private var quietChecks: [String: Task<Void, Never>] = [:]
    private var settledWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var nextSettledWaiter = 0
    /// Model texts to summarize by digest, and their digests, most recently asked for last.
    var modelTexts: [String: String] = [:]
    var modelOrder: [String] = []
    var running: Run?
    var runCount = 0
    var holds: Set<Hold> = []
    /// Rate limits since a run last ended any other way.
    var rateLimits = 0

    /// Keeps the model's lines at `storeURL` across launches.
    public convenience init(clock: any Clock<Duration>, summarizer: any DocumentSummarizer, storeURL: URL) {
        self.init(clock: clock, summarizer: summarizer, store: SummaryStore(url: storeURL, version: summarizer.version), reading: SummaryReader.read)
    }

    init(
        clock: any Clock<Duration>,
        summarizer: any DocumentSummarizer = UnavailableSummarizer(),
        quietPeriod: Duration = .seconds(10),
        modelTimeout: Duration = .seconds(30),
        store: SummaryStore? = nil,
        reading read: @escaping Reader
    ) {
        self.clock = clock
        self.summarizer = summarizer
        self.quietPeriod = quietPeriod
        self.modelTimeout = modelTimeout
        self.store = store
        self.read = read
        kept = store?.load() ?? [:]
        useCount = kept.values.map(\.lastUsed).max() ?? 0
    }

    /// `node`'s summary, or `nil` for anything but a Markdown file.
    public func summary(for node: FileTreeNode) -> FileSummary? {
        guard node.kind == .markdown else {
            return nil
        }
        return summary(forFileAt: node.realPath)
    }

    /// The summary of the Markdown file at real path `path`, as a row's, for a note no row may be showing.
    public func summary(forFileAt path: String) -> FileSummary {
        adopt(path)
        touch(path)
        if let summary = live[path]?.summary {
            return summary
        }
        let summary = FileSummary(path: path, state: entries[path].map { Self.state(of: $0) } ?? .pending, tasks: shownTasks(at: path))
        live[path] = WeakSummary(summary: summary)
        if live.count >= sweepsLiveAt {
            live = live.filter { $0.value.summary != nil }
            sweepsLiveAt = max(64, live.count * 2)
        }
        return summary
    }

    /// Checks `summary`'s file, then again after it changes, until the returned watch ends.
    public func beginWatching(_ summary: FileSummary) -> SummaryWatch {
        watchers[summary.path, default: 0] += 1
        // Every watch, not just the first: a file another watch held may have changed while no window's monitor heard.
        request(summary.path)
        return SummaryWatch(summaries: self, summary: summary)
    }

    /// Watches `summary` until the calling task is cancelled, as a row's `.task` is when the row scrolls away.
    public func watch(_ summary: FileSummary) async {
        let watch = beginWatching(summary)
        let cancellation = CancellationWait()
        await withTaskCancellationHandler {
            await cancellation.wait()
        } onCancel: {
            cancellation.cancel()
        }
        watch.end()
    }

    /// Checks the files at real paths `paths` now, rather than once a monitor reports them changed, returning once no
    /// check or model run is under way: a monitor suspended in the background reports nothing.
    public func check(_ paths: [String]) async {
        paths.forEach(request)
        await settled()
    }

    func endWatching(_ summary: FileSummary) {
        let path = summary.path
        guard let count = watchers[path] else {
            return
        }
        guard count <= 1 else {
            watchers[path] = count - 1
            return
        }
        watchers[path] = nil
        requests.removeAll { $0 == path }
        quietChecks.removeValue(forKey: path)?.cancel()
        touch(path)
    }

    /// A batch of change events: a shown file checks again once it has gone `quietPeriod` without changing, and a
    /// file that went away is forgotten.
    public func filesChanged(_ events: [WorkspaceFileEvent]) {
        // Matched by each file's folders against the batch's paths: a checkout's thousands of events times every kept
        // entry would hold the main thread for seconds.
        let changed = Set(events.map { Self.trimmed($0.path) })
        // Not `.renamed`, which flags a move's destination too, where `itemMoved` just carried an entry its row has yet
        // to ask for. A path moved away keeps its entry, which `stat` corrects should a file appear there.
        let gone = Set(events.filter { $0.flags.contains(.removed) }.map { Self.trimmed($0.path) })
        // Coalesced or dropped events may name any folder, or none a file's path runs through.
        let rescans = events.contains { !$0.flags.isDisjoint(with: [.mustRescan, .rootChanged]) }
        for path in watchers.keys where rescans || Self.isUnder(path, any: changed) {
            checkWhenQuiet(path)
        }
        guard !gone.isEmpty else {
            return
        }
        let count = entries.count + kept.count
        // A trashed entry waits for Put Back, which a monitor that hears the trash as a deletion would otherwise forestall.
        for (path, entry) in entries where watchers[path] == nil && entry.trashes == 0 && Self.isUnder(path, any: gone) {
            entries[path] = nil
        }
        // `kept` holds no paths to match a folder's files by: theirs age out instead.
        if !kept.isEmpty {
            // Hashed only for Markdown files, all `kept` holds: a checkout removes thousands of others.
            for path in gone where MarkdownFileTypes.extensions.contains((path as NSString).pathExtension.lowercased()) {
                kept[SummaryStore.key(of: path)] = nil
            }
        }
        if entries.count + kept.count < count {
            keptChanged()
        }
    }

    /// Whether `path` or a folder it's in is one of `paths`.
    private static func isUnder(_ path: String, any paths: Set<String>) -> Bool {
        var current = Substring(path)
        while true {
            if paths.contains(String(current)) {
                return true
            }
            guard let slash = current.lastIndex(of: "/"), slash != current.startIndex else {
                return paths.contains("/")
            }
            current = current[..<slash]
        }
    }

    private static func trimmed(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Markneat made the file at `url`: its row is one line from the start, rather than holding one for a read, and any text
    /// it was made with is read next.
    public func fileCreated(at url: URL) {
        let path = FileTreeLister.realPath(of: url)
        // Adopted to be replaced, or the line kept for the path would be written back once this entry moves away.
        adopt(path)
        useCount += 1
        entries[path] = Entry(lastUsed: useCount)
        evictIfFull()
    }

    /// Markneat moved or renamed the item at real path `from` to `destination`, its files' summaries with it: the rows
    /// there show them at once, and a check confirms them.
    public func itemMoved(from: String, to destination: String) {
        adopt(from)
        moveLiveTasks(from: from, to: destination)
        let prefix = from + "/"
        let renamed = (from as NSString).lastPathComponent != (destination as NSString).lastPathComponent
        for (path, entry) in entries where path == from || path.hasPrefix(prefix) {
            keptChanged()
            entries[path] = nil
            // A summary leaves out a line that repeats the file's name, so a renamed file's is read again.
            var carried = entry
            if path == from && renamed {
                carried.stamp = nil
            }
            let landed = destination + path.dropFirst(from.count)
            adopt(landed)
            entries[landed] = carried
        }
    }

    /// Markneat moved the item at real path `path` to the Trash: the summaries this launch has of its files leave the disk
    /// now, rather than lingering until newer ones push them out.
    public func itemTrashed(at path: String) {
        adopt(path)
        countTrashes(under: path) { $0 += 1 }
    }

    /// What `itemTrashed(at:)` was told of came back to real path `path`, as Put Back does.
    public func itemPutBack(at path: String) {
        countTrashes(under: path) { $0 = max($0 - 1, 0) }
    }

    private func countTrashes(under path: String, _ change: (inout Int) -> Void) {
        let prefix = path + "/"
        for (key, var entry) in entries where key == path || key.hasPrefix(prefix) {
            change(&entry.trashes)
            entries[key] = entry
        }
        keptChanged()
    }

    /// Quiet-period checks waiting.
    var pendingChecks: Int {
        quietChecks.count
    }

    /// Returns once no read or model run is queued or under way, but for runs a hold keeps, or once the task is
    /// cancelled, as by a test's time limit, which can't end a wait on a run nothing will finish.
    func settled() async {
        guard !isIdle else {
            return
        }
        let id = nextSettledWaiter
        nextSettledWaiter += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume()
                    return
                }
                settledWaiters[id] = continuation
            }
        } onCancel: {
            Task { @MainActor in
                self.settledWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    private var isIdle: Bool {
        !isReading && requests.isEmpty && running == nil && (modelOrder.isEmpty || !holds.isEmpty)
    }

    func resumeIfSettled() {
        guard isIdle else {
            return
        }
        let waiters = settledWaiters.values
        settledWaiters = [:]
        waiters.forEach { $0.resume() }
    }

    // MARK: - Checks

    private func checkWhenQuiet(_ path: String) {
        quietChecks[path]?.cancel()
        quietChecks[path] = Task { [clock, quietPeriod] in
            // Cancelled after waking, its entry is already the next change's.
            guard (try? await clock.sleep(for: quietPeriod)) != nil, !Task.isCancelled else {
                return
            }
            quietChecks[path] = nil
            request(path)
        }
    }

    func request(_ path: String) {
        requests.removeAll { $0 == path }
        requests.append(path)
        readNext()
    }

    private func readNext() {
        guard !isReading else {
            return
        }
        guard let index = requests.lastIndex(where: { entries[$0] == nil }) ?? requests.indices.last else {
            resumeIfSettled()
            return
        }
        let path = requests.remove(at: index)
        isReading = true
        let entry = entries[path]
        let known = entry?.model == .provisional && summarizer.isAvailable && holds.isEmpty ? nil : entry?.stamp
        let read = read
        let summarizer = summarizer
        queue.async {
            let result = read(path, known, summarizer.inputLimit)
            Task { @MainActor in
                self.finish(path, result)
            }
        }
    }

    private func finish(_ path: String, _ result: SummaryRead) {
        isReading = false
        switch result {
        case .unchanged:
            if (entries[path]?.trashes ?? 0) != 0 {
                entries[path]?.trashes = 0
                keptChanged()
            }
            // A row drawn before `itemMoved` carried its entry here shows what was kept for the path before.
            showEntry(at: path)
        case .gone:
            if entries.removeValue(forKey: path) != nil {
                keptChanged()
            }
            showEntry(at: path)
        case .unreadable:
            // Checked afresh each time: a download leaves its stamp as it was.
            blankEntry(at: path)
        case .read(let stamp, let input):
            adopt(path)
            useCount += 1
            let old = entries[path]
            let entry = modelEntry(for: input, replacing: old, stamp: stamp, lastUsed: useCount)
            entries[path] = entry
            if old?.kept != nil, entry.kept == nil {
                keptChanged()
            }
            evictIfFull()
            showEntry(at: path)
            runNext()
        }
        readNext()
    }

    /// Forgets what the file at `path` said, on disk too, as a note locked since may not leave it there.
    func blankEntry(at path: String) {
        adopt(path)
        forgetLine(at: path)
        useCount += 1
        entries[path] = Entry(lastUsed: useCount)
        evictIfFull()
        showEntry(at: path)
    }

    func showEntry(at path: String) {
        guard let summary = live[path]?.summary else {
            return
        }
        if summary.state != Self.state(of: entries[path]) {
            summary.state = Self.state(of: entries[path])
        }
        let tasks = shownTasks(at: path)
        if summary.tasks != tasks {
            summary.tasks = tasks
        }
    }

    private func touch(_ path: String) {
        guard entries[path] != nil else {
            return
        }
        useCount += 1
        entries[path]?.lastUsed = useCount
        needsSave = true
    }

    private func evictIfFull() {
        guard entries.count + kept.count > Self.capacity else {
            return
        }
        // Older than any entry this launch has shown.
        if let oldest = kept.min(by: { $0.value.lastUsed < $1.value.lastUsed }) {
            kept[oldest.key] = nil
            return
        }
        let oldest = entries.filter { watchers[$0.key] == nil }.min { $0.value.lastUsed < $1.value.lastUsed }
        if let oldest {
            entries[oldest.key] = nil
        }
    }

    static func state(of entry: Entry?) -> FileSummary.State {
        guard let entry else {
            return .empty
        }
        switch entry.model {
        case .done:
            return entry.summary.map(FileSummary.State.text) ?? .empty
        case .pending:
            return entry.summary.map(FileSummary.State.text) ?? .loading
        case .none, .declined, .provisional:
            return entry.excerpt.map(FileSummary.State.text) ?? .empty
        }
    }
}

struct WeakSummary {
    weak var summary: FileSummary?
}

/// Resumes `wait()` once `cancel()` is called, before or after.
private final class CancellationWait: Sendable {
    private let state = Mutex<(isCancelled: Bool, continuation: CheckedContinuation<Void, Never>?)>((false, nil))

    func wait() async {
        await withCheckedContinuation { continuation in
            let isCancelled = state.withLock { state in
                if !state.isCancelled {
                    state.continuation = continuation
                }
                return state.isCancelled
            }
            if isCancelled {
                continuation.resume()
            }
        }
    }

    func cancel() {
        let continuation = state.withLock { state in
            state.isCancelled = true
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume()
    }
}
