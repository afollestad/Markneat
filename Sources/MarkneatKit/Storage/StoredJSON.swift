import Foundation

/// A JSON file Markneat keeps for itself in Application Support, such as `workspaces.json`.
///
/// Files are pretty-printed with sorted keys and a final newline, so a re-save of unchanged state writes identical
/// bytes. A file that won't decode is moved aside rather than overwritten (`UndecodableFileBackup`).
struct StoredJSON<Value: Codable> {
    let url: URL

    /// `read()`, or `nil` when the file can't be read.
    func load() -> Value? {
        try? read()
    }

    /// The stored value, or `nil` when there's no file or it doesn't decode. Throws when it's there but can't be read, as
    /// before the device's first unlock since it started, when a push can launch the app.
    func read() throws -> Value? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        if let value = try? JSONDecoder().decode(Value.self, from: data) {
            return value
        }
        UndecodableFileBackup.preserve(url)
        return nil
    }

    func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// Moves a file Markneat could not decode aside as `<name>.corrupt-<timestamp>.<ext>`, beside it.
///
/// Stores fall back to defaults when their file doesn't decode, and the next change rewrites the file; without this,
/// that write would destroy whatever it held (a hand edit worth repairing, or a newer version's format). Moving rather
/// than copying means a later launch doesn't back the same file up again.
enum UndecodableFileBackup {
    @discardableResult
    static func preserve(_ url: URL, now: Date = Date()) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: now)
        let stem = url.deletingPathExtension().lastPathComponent
        let suffix = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
        let directory = url.deletingLastPathComponent()
        var candidate = directory.appendingPathComponent("\(stem).corrupt-\(stamp)\(suffix)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem).corrupt-\(stamp)-\(counter)\(suffix)")
            counter += 1
        }
        do {
            try FileManager.default.moveItem(at: url, to: candidate)
            return candidate
        } catch {
            return nil
        }
    }
}
