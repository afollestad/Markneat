import Foundation
import Synchronization

/// The files waiting for a check and what checks found, between the main actor and the queue the checks run on, one
/// at a time (`Sources/MarkneatKit/AGENTS.md`): rows on show first, then the rest in Finder's order.
final class TagScan: Sendable {
    typealias Reader = @Sendable (_ path: String, _ known: SummaryStamp?) -> TagRead

    /// Checks between handing results to the main actor, which also takes them every `WorkspaceTagIndex.batchDelay`.
    static let batchSize = 256

    private struct State {
        /// By path, the stamp its tags were read at.
        var pending: [String: SummaryStamp?] = [:]
        var order: [String] = []
        var cursor = 0
        /// Asked for by rows, the latest last.
        var urgent: [String] = []
        var results: [(path: String, read: TagRead)] = []
        /// Whether `resultsReady` was called since the last `drain()`.
        var isAnnounced = false
        var isRunning = false
        var isStopped = false

        mutating func take() -> (path: String, known: SummaryStamp?)? {
            while let path = urgent.popLast() {
                if let known = pending.removeValue(forKey: path) {
                    return (path, known)
                }
            }
            while cursor < order.count {
                let path = order[cursor]
                cursor += 1
                if let known = pending.removeValue(forKey: path) {
                    return (path, known)
                }
            }
            order = []
            cursor = 0
            return nil
        }
    }

    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "com.afollestad.markneat.tags", qos: .utility)
    private let root: URL
    private let read: Reader

    init(root: URL, reading read: @escaping Reader) {
        self.root = root
        self.read = read
    }

    /// Queues checks of `files` (paths from the root) against their stamps; a file already waiting takes the newer stamp.
    /// Those of `first` waiting go first. A scan this starts calls `resultsReady` on its queue when results wait for
    /// `drain()`, and as it ends.
    func check(
        _ files: [(path: String, known: SummaryStamp?)],
        first: some Sequence<String>,
        resultsReady: @escaping @Sendable () -> Void
    ) {
        let starts = state.withLock { state in
            guard !state.isStopped else {
                return false
            }
            state.order += files.lazy.map(\.path).filter { state.pending.index(forKey: $0) == nil }
            for (path, known) in files {
                state.pending.updateValue(known, forKey: path)
            }
            state.urgent += first.filter { state.pending[$0] != nil }
            guard !state.isRunning, !state.pending.isEmpty else {
                return false
            }
            state.isRunning = true
            return true
        }
        if starts {
            queue.async { [self] in run(resultsReady) }
        }
    }

    /// Checks those of `paths` waiting before the rest.
    func prioritize(_ paths: some Sequence<String>) {
        state.withLock { state in
            state.urgent += paths.filter { state.pending[$0] != nil }
        }
    }

    /// Returns once the checks under way as it's called end.
    func finished() async {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume()
            }
        }
    }

    /// The results so far, and whether no check is waiting or under way.
    func drain() -> (results: [(path: String, read: TagRead)], isIdle: Bool) {
        state.withLock { state in
            defer {
                state.results = []
                state.isAnnounced = false
            }
            return (state.results, !state.isRunning)
        }
    }

    /// Drops every waiting check; a read under way finishes.
    func stop() {
        state.withLock { state in
            state.isStopped = true
            state.pending = [:]
            state.urgent = []
        }
    }

    private func run(_ resultsReady: @Sendable () -> Void) {
        while let job = next() {
            let found = read(WorkspacePaths.url(of: job.path, in: root).path, job.known)
            let announces = state.withLock { state in
                state.results.append((job.path, found))
                guard !state.isAnnounced, state.results.count >= Self.batchSize else {
                    return false
                }
                state.isAnnounced = true
                return true
            }
            if announces {
                resultsReady()
            }
        }
        resultsReady()
    }

    private func next() -> (path: String, known: SummaryStamp?)? {
        state.withLock { state in
            if let job = state.take() {
                return job
            }
            state.isRunning = false
            return nil
        }
    }
}

extension WorkspaceTagIndex {
    /// Deletes the tag caches in `directory` (`AppStorageProfile.tagIndexesDirectory`) no window has opened for months,
    /// but `keeping`'s, which a window may be about to.
    public nonisolated static func pruneCaches(in directory: URL, keeping: [URL]) {
        TagIndexStore.prune(directory, keeping: Set(keeping.map(\.lastPathComponent)))
    }

    /// Forgets the tags kept at `storeURL` of files in `root` changed since, as some were found locked while nothing
    /// indexes it. Blocking.
    public nonisolated static func forgetChangedTags(in root: URL, at storeURL: URL) {
        TagIndexStore(url: storeURL).forgetChangedTags(in: root)
    }

    /// Forgets the tags of files changed since they were read, as some were found locked, and writes the rest: one may have
    /// moved before that, and iOS can suspend the app before its change events come.
    public func forgetChangedTags() async {
        // What the last launch kept, or it's there until the next save.
        await load()
        // An open one is never checked, and with no stamp isn't written: suspended, its editor hears of no move either.
        for path in liveFiles where entries[path]?.stamp != nil {
            entries[path]?.stamp = nil
            keptChanged()
        }
        // What's known now, ahead of a first scan that may be long.
        await flush()
        check(entries.filter { !$0.value.tags.isEmpty }.map(\.key))
        await settled()
        await flush()
    }
}
