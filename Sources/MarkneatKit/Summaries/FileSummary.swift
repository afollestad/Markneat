import Foundation
import Observation

/// One Markdown file's line in the sidebar and the widgets, observed apart from every other's (`DocumentSummaries.summary(for:)`).
@MainActor
@Observable
public final class FileSummary {
    public enum State: Equatable, Sendable {
        /// Not read yet: the line is held, blank, so the row doesn't grow as it arrives.
        case pending
        /// The model is writing the line: the row shows a placeholder.
        case loading
        /// Nothing to say: the row is one line.
        case empty
        case text(String)
    }

    public internal(set) var state: State
    public internal(set) var tasks: TaskProgress
    /// Whether a password locks the file, as last read.
    public internal(set) var isLocked: Bool
    /// The file's real path, which the summary is kept by.
    @ObservationIgnored let path: String

    init(path: String, state: State, tasks: TaskProgress = .none, isLocked: Bool = false) {
        self.path = path
        self.state = state
        self.tasks = tasks
        self.isLocked = isLocked
    }
}

/// A hold on a summary while a row or a widget shows it (`DocumentSummaries.beginWatching(_:)`).
@MainActor
public final class SummaryWatch {
    private weak var summaries: DocumentSummaries?
    private let summary: FileSummary
    private var isEnded = false

    init(summaries: DocumentSummaries, summary: FileSummary) {
        self.summaries = summaries
        self.summary = summary
    }

    public func end() {
        guard !isEnded else {
            return
        }
        isEnded = true
        summaries?.endWatching(summary)
    }
}
