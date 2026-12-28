import Foundation

/// `summaries.json`: the model's lines across launches, keyed by a digest of each file's real path, so the file names
/// no path. Only the model's work is kept: a read makes an excerpt in milliseconds.
struct SummaryStore: Sendable {
    /// Bump when `File` changes shape.
    static let format = 1

    struct Kept: Codable, Equatable, Sendable {
        var stamp: SummaryStamp?
        var digest: String?
        /// The model's line, or a declined file's excerpt.
        var line: String?
        var isDeclined: Bool
        /// `nil` in a file written before tasks were counted.
        var tasks: TaskProgress?
        var lastUsed: Int
    }

    private struct File: Codable {
        var format: Int
        var summarizer: Int
        /// The macOS version and build that wrote it.
        var system: String
        var entries: [String: Kept]
    }

    let url: URL
    /// The summarizer's.
    let version: Int
    let system: String

    init(url: URL, version: Int, system: String = ProcessInfo.processInfo.operatingSystemVersionString) {
        self.url = url
        self.version = version
        self.system = system
    }

    static func key(of path: String) -> String {
        // An accented name reaches here spelled either way.
        SummaryInput.digest(of: path.precomposedStringWithCanonicalMapping)
    }

    /// The kept entries by `key(of:)`; none when there's no file or it won't decode, which is then deleted.
    func load() -> [String: Kept] {
        guard let data = try? Data(contentsOf: url) else {
            return [:]
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.format == Self.format else {
            // Unlike settings, nothing a person wrote: model runs make it all again.
            try? FileManager.default.removeItem(at: url)
            return [:]
        }
        guard file.summarizer == version else {
            return [:]
        }
        // A macOS update can bring the model a language or rules it declined a note for.
        return file.system == system ? file.entries : file.entries.filter { !$0.value.isDeclined }
    }

    /// Blocking: run it off the main actor.
    func save(_ entries: [String: Kept]) {
        guard let data = try? JSONEncoder().encode(File(format: Self.format, summarizer: version, system: system, entries: entries)) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else {
            return
        }
        // Set on each write: an atomic write replaces the file, and its attributes with it.
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
