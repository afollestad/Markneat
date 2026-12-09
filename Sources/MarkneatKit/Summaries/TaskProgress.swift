import Foundation

/// How many of a note's task items are checked, which its sidebar row shows.
public struct TaskProgress: Codable, Sendable, Hashable {
    public let done: Int
    public let total: Int

    /// No task items, or none a row may show.
    public static let none = TaskProgress(done: 0, total: 0)

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }

    /// Every task item in `document`, nested ones too, each once however many blocks it holds. Stops early when the
    /// calling task is cancelled.
    init(counting document: MarkdownDocument) {
        var done = 0
        var total = 0
        var counted = Set<UInt64>()
        var previous: ContainerPath?
        for (index, leaf) in document.leaves.enumerated() {
            if index.isMultiple(of: 4_096), Task.isCancelled {
                break
            }
            // An item's leaves share one path, so only the first of them can add a task.
            guard leaf.containers !== previous else {
                continue
            }
            previous = leaf.containers
            for case .listItem(let item) in leaf.containers.frames {
                if let checked = item.task, counted.insert(item.itemID).inserted {
                    total += 1
                    done += checked ? 1 : 0
                }
            }
        }
        self.init(done: done, total: total)
    }

    /// The open note's, `none` once its file as last read or saved is longer than a summary reads
    /// (`SummaryInput.readLimit`), as its row would show from disk.
    @concurrent
    public static func ofOpenDocument(_ document: MarkdownDocument) async -> TaskProgress {
        document.source.bytes.count > SummaryInput.readLimit ? .none : TaskProgress(counting: document)
    }
}
