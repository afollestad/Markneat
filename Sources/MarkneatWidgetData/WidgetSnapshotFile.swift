import Foundation

/// `widgets.json`, which the app writes and the widget extension reads.
public struct WidgetSnapshotFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Where the iOS app keeps the rest of its data.
    public static func url(inContainer container: URL) -> URL {
        container.appendingPathComponent("Library/Application Support/widgets.json")
    }

    public func load() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Writes `snapshot` unless the file already holds it, and says whether it wrote: each write is worth a reload of
    /// every widget, which iOS rations.
    @discardableResult
    public func save(_ snapshot: WidgetSnapshot) throws -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)
        if (try? Data(contentsOf: url)) == data {
            return false
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return true
    }
}
