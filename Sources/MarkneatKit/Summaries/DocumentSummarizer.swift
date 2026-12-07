import Foundation

/// What a model said of a document's text.
public enum SummaryOutcome: Sendable, Equatable {
    case summary(String)
    /// Final for this text: the excerpt stands.
    case declined
    /// Not now: the model is off, not ready, busy, or cancelled; asked again later.
    case unavailable
    /// Not now, nor until `retryAfter` when the model says.
    case rateLimited(retryAfter: Duration?)
}

/// Writes a document's one-line summary; the app's runs Apple's on-device model, which Kit never links.
public protocol DocumentSummarizer: Sendable {
    /// The most characters of a document's text one run takes; 0 runs nothing.
    var inputLimit: Int { get }
    /// Whether a run now could succeed; while it can't, rows show their excerpts rather than wait.
    var isAvailable: Bool { get }
    /// Changes with anything that changes its lines, such as its prompt: lines kept from another version are dropped.
    var version: Int { get }
    func summarize(_ text: String) async -> SummaryOutcome
}

/// A summarizer that never runs, for tests and demo mode: every row shows its excerpt.
public struct UnavailableSummarizer: DocumentSummarizer {
    public init() {}

    public var inputLimit: Int {
        0
    }

    public var isAvailable: Bool {
        false
    }

    public var version: Int {
        0
    }

    public func summarize(_ text: String) async -> SummaryOutcome {
        .unavailable
    }
}
