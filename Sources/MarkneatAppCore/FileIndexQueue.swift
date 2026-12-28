import Foundation
import MarkneatKit
import Observation

/// A workspace's Markdown files and folders, crawled the first time something needs them and kept current from file
/// events, each crawl or update after the one before.
@Observable
package final class FileIndexQueue {
    package var index: WorkspaceFileIndex? {
        didSet { if let index { onIndex?(index) } }
    }
    @ObservationIgnored package var onIndex: ((WorkspaceFileIndex) -> Void)?
    /// The crawl and index updates under way, in order, and a count telling stale ones apart.
    @ObservationIgnored private var chain: [Task<Void, Never>] = []
    @ObservationIgnored private var generation = 0

    package init() {}

    /// The crawl or index update under way last, which the next one waits for.
    package var indexing: Task<Void, Never>? {
        chain.last
    }

    /// Crawls `root`, unless it's indexed or being crawled; file events keep it current after.
    package func load(_ root: URL) {
        guard index == nil, indexing == nil else {
            return
        }
        enqueue { _ in await WorkspaceFileIndex.crawl(root) }
    }

    /// Applies file events' changes to the index.
    package func update(for events: [WorkspaceFileEvent]) {
        guard index != nil || indexing != nil else {
            return
        }
        enqueue { index in await index?.updated(for: events) }
    }

    /// Crawls the workspace again, for a file found gone before its event came.
    package func recrawl() {
        enqueue { index in
            guard let index else {
                return nil
            }
            return await WorkspaceFileIndex.crawl(index.root)
        }
    }

    /// Drops the index, stopping every crawl and update under way: an update queued behind a crawl doesn't stop the
    /// crawl it waits on.
    package func forget() {
        generation += 1
        chain.forEach { $0.cancel() }
        chain = []
        index = nil
    }

    /// Waits for the crawl or update under way as it's called, and, while there's no index yet, for the crawl that
    /// makes one; not for updates queued after, which files changing all the time (a build writing into the workspace)
    /// would keep coming.
    package func settled() async -> WorkspaceFileIndex? {
        var waited = indexing
        await waited?.value
        // Each task once: one finished stays in the chain until its clean-up runs.
        while index == nil, let task = indexing, task != waited {
            waited = task
            await task.value
        }
        return index
    }

    /// Runs `update` on the index once every earlier one has, and keeps its result unless the index was dropped
    /// meanwhile.
    private func enqueue(_ update: @escaping (WorkspaceFileIndex?) async -> WorkspaceFileIndex?) {
        let generation = generation
        let previous = indexing
        let task = Task { [weak self] in
            await previous?.value
            guard let self, self.generation == generation else {
                return
            }
            let updated = await update(index)
            guard self.generation == generation, let updated, updated != index else {
                return
            }
            index = updated
        }
        chain.append(task)
        Task { [weak self] in
            await task.value
            self?.chain.removeAll { $0 == task }
        }
    }
}
