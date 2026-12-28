import Foundation
import Synchronization

/// One workspace's tags across launches (`AppStorageProfile.tagIndexURL(for:)`): each file's stamp and tags, so a launch
/// reads only the files that changed. Blocking: run it off the main actor.
struct TagIndexStore: Sendable {
    /// Bump when `File` changes shape, or `FrontMatterHead` reads tags differently: kept tags stand until a file changes.
    static let format = 1
    /// Caches no window has opened for this long are deleted (`prune(_:keeping:now:)`).
    static let unusedLifetime: TimeInterval = 90 * 24 * 60 * 60

    struct Kept: Codable, Equatable, Sendable {
        /// From the workspace's root.
        var path: String
        var stamp: SummaryStamp
        var tags: [String]
    }

    private struct File: Codable {
        var format: Int
        /// `FrontMatterFields.version`.
        var reader: Int
        var files: [Kept]
    }

    let url: URL

    /// What's kept; nothing when there's no file, or it's from another format or reading of tags.
    func load(now: Date = Date()) -> [Kept] {
        guard let data = try? Data(contentsOf: url) else {
            return []
        }
        // Marks it used, for `prune(_:keeping:now:)`.
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.format == Self.format,
              file.reader == FrontMatterFields.version else {
            return []
        }
        return file.files
    }

    func save(_ files: [Kept]) {
        guard let data = try? JSONEncoder().encode(File(format: Self.format, reader: FrontMatterFields.version, files: files)) else {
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

    /// Two at once would each write back what the other forgot.
    private static let forgetting = Mutex(())

    /// Forgets the tags of files in the workspace at `root` changed since they were read, as some were found locked while no
    /// window has it open. One may have moved before that, and another file taken its place.
    func forgetChangedTags(in root: URL) {
        Self.forgetting.withLock { _ in
            guard let data = try? Data(contentsOf: url) else {
                return
            }
            guard let file = try? JSONDecoder().decode(File.self, from: data), file.format == Self.format,
                  file.reader == FrontMatterFields.version else {
                // Nothing reads it again.
                try? FileManager.default.removeItem(at: url)
                return
            }
            let kept = file.files.filter { note in
                note.tags.isEmpty || note.stamp == SummaryStamp(path: root.appendingPathComponent(note.path).path)
            }
            if kept.count < file.files.count {
                save(kept)
            }
        }
    }

    /// Deletes the caches in `directory` unused for `unusedLifetime`, those of folders since moved or forgotten outside
    /// Markneat, which nothing else would; never those named in `keeping`.
    static func prune(_ directory: URL, keeping: Set<String> = [], now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let caches = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        for cache in caches where !keeping.contains(cache.lastPathComponent) {
            guard let modified = try? cache.resourceValues(forKeys: keys).contentModificationDate,
                  now.timeIntervalSince(modified) > unusedLifetime else {
                continue
            }
            try? FileManager.default.removeItem(at: cache)
        }
    }
}
