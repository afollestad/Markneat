import Foundation

/// Reads a file to send: inline when small, otherwise as a staged copy, which can't change under the upload.
struct SyncFileReader {
    /// A file read to send.
    struct Read {
        let content: SyncContent
        let digest: String
        /// The content as text a merge can use.
        let text: Data?
        var staged: URL?
    }

    /// Files at or under this size travel inside their record; larger ones as an asset.
    static let inlineLimit = 500 * 1_024
    /// Text files at or under this size keep their agreed content for merging; larger ones conflict instead.
    static let mergeLimit = 5 * 1_024 * 1_024

    /// Where staged copies go.
    let staging: URL

    /// The file at `url`, `size` bytes now; a staged copy's digest is computed again only when the file changed since
    /// `entry` was made.
    func read(_ url: URL, size: Int, entry: SyncBaseStore.Entry, current: ScannedItem) -> Read? {
        if size <= Self.inlineLimit {
            guard let data = try? Data(contentsOf: url) else {
                return nil
            }
            return Read(content: .inline(data), digest: SyncDigest.of(data), text: Self.mergeableText(data))
        }
        guard let copy = stage(url) else {
            return nil
        }
        let unchanged = current.size == entry.size && current.modified == entry.modified
        guard let digest = (unchanged ? entry.digest : nil) ?? SyncDigest.ofFile(copy) else {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
        let text = size <= Self.mergeLimit ? Self.mergeableText(try? Data(contentsOf: copy)) : nil
        return Read(content: .file(copy), digest: digest, text: text, staged: copy)
    }

    /// `data` when it's text a line merge can take: UTF-8, no larger than `mergeLimit`, and not a locked note's, whose
    /// lines merged would never open again.
    static func mergeableText(_ data: Data?) -> Data? {
        text(data).flatMap { LockedNoteEnvelope.isLocked($0) ? nil : $0 }
    }

    /// `mergeableText(_:)`, or a locked note's envelope, for telling a whole version from another.
    static func text(_ data: Data?) -> Data? {
        guard let data, data.count <= mergeLimit, String(data: data, encoding: .utf8) != nil else {
            return nil
        }
        return data
    }

    /// A copy of `url` to send as an asset; on APFS a clone.
    private func stage(_ url: URL) -> URL? {
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let copy = staging.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }
}
