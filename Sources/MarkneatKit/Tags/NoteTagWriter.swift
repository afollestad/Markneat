import CryptoKit
import Foundation

/// Adds or removes a tag in a note on disk, as its front matter header would (`SourceCommands.frontMatter(_:in:)`). Only
/// the text up to where the header gives up looking for the front matter's end is decoded and rewritten: the body is
/// never decoded, and keeps its bytes.
public enum NoteTagWriter {
    /// A change as written: undoing puts the front matter's bytes back while the note is as written, and makes the
    /// opposite change otherwise.
    public struct Written: Sendable, Equatable {
        public let url: URL
        public let edit: FrontMatterEdit
        let digest: Data
        let before: [UInt8]
        /// How many bytes took `before`'s place.
        let afterCount: Int
    }

    public enum Refusal: LocalizedError, Equatable {
        case readOnly(ReadOnlyReason)
        /// Front matter the header shows as its text.
        case unreadableFrontMatter

        public var errorDescription: String? {
            switch self {
            case .readOnly(.notWritable): "You don't have permission to change this note."
            case .readOnly(.undecodable): "This note isn't valid text in any encoding Markneat reads, and changing it could damage it."
            case .unreadableFrontMatter: "Its properties are written in a way Markneat can't change. Open the note to edit them as text."
            }
        }
    }

    /// Makes `edit`, `.addTag` or `.removeTag`, in the note at `url`; nil when it has the tag already, or lacks it.
    @discardableResult
    public static func write(_ edit: FrontMatterEdit, to url: URL, rewrites: RewriteExpectations?) throws -> Written? {
        var isUnreadable = false
        var spans = (before: 0, after: 0)
        let result = MarkdownFileStore.rewrite(url, rewrites: rewrites) { file in
            isUnreadable = false
            switch applying(edit, to: file.source.bytes) {
            case .unreadable:
                isUnreadable = true
                return nil
            case .unchanged:
                return nil
            case .changed(let bytes, let replaced, let replacement):
                spans = (replaced, replacement)
                return (bytes, [])
            }
        }
        guard let (read, wrote) = try written(result) else {
            if isUnreadable {
                throw Refusal.unreadableFrontMatter
            }
            return nil
        }
        return Written(url: url, edit: edit, digest: Data(SHA256.hash(data: wrote)), before: Array(read[..<spans.before]), afterCount: spans.after)
    }

    /// Undoes `written`; once the note changed since, by the opposite change, which may find nothing to do.
    public static func undo(_ written: Written, rewrites: RewriteExpectations?) throws {
        let result = MarkdownFileStore.rewrite(written.url, rewrites: rewrites) { file in
            let bytes = file.source.bytes
            if bytes.count >= written.afterCount, Data(SHA256.hash(data: bytes)) == written.digest {
                return (written.before + bytes[written.afterCount...], [])
            }
            guard let opposite = opposite(of: written.edit), case .changed(let bytes, _, _) = applying(opposite, to: bytes) else {
                return nil
            }
            return (bytes, [])
        }
        _ = try self.written(result)
    }

    // MARK: - Editing

    enum Applied: Equatable {
        case unchanged
        case unreadable
        /// `bytes`, whose first `replacement` bytes took the place of the first `replaced`.
        case changed([UInt8], replaced: Int, replacement: Int)
    }

    /// `edit` made in `bytes`, a note's text as UTF-8.
    static func applying(_ edit: FrontMatterEdit, to bytes: [UInt8]) -> Applied {
        // Bridged: `String(bytes:encoding:)` and `NSString(string:)` drop a leading U+FEFF (a second byte order mark),
        // which the byte offsets count.
        // swiftlint:disable:next optional_data_string_conversion
        let head = String(decoding: bytes[..<headEnd(of: bytes)], as: UTF8.self) as NSString
        let lines = SourceLines(text: head, states: { _ in .normal })
        guard let (replaced, text) = SourceCommands.frontMatter(edit, in: lines) else {
            let first = lines.line(startingAt: 0, in: .normal)
            let isReadable = first.kind != .frontMatter
                || SourceCommands.frontMatter(in: lines).map { FrontMatterFields(reading: $0.text) != nil } == true
            return isReadable ? .unchanged : .unreadable
        }
        let replacedBytes = head.substring(to: replaced).utf8.count
        let written = Array(text.utf8)
        return .changed(written + bytes[replacedBytes...], replaced: replacedBytes, replacement: written.count)
    }

    /// Where the bytes the front matter may span end: whole lines past the most `SourceCommands.frontMatter(in:)` reads
    /// (`MarkdownDocument.headerLengthLimit` UTF-16 units, three bytes at most each).
    private static func headEnd(of bytes: [UInt8]) -> Int {
        let reach = 3 * MarkdownDocument.headerLengthLimit
        guard bytes.count > reach else {
            return bytes.count
        }
        return bytes[reach...].firstIndex(of: 0x0A).map { $0 + 1 } ?? bytes.count
    }

    private static func opposite(of edit: FrontMatterEdit) -> FrontMatterEdit? {
        switch edit {
        case .addTag(let tag): .removeTag(tag)
        case .removeTag(let tag): .addTag(tag)
        default: nil
        }
    }

    /// What `result` read and wrote; nil when it changed nothing.
    private static func written(_ result: MarkdownFileStore.Rewrite) throws -> (read: [UInt8], wrote: [UInt8])? {
        switch result {
        case .unread(let error), .failed(let error):
            throw error
        case .readOnly(let reason):
            throw Refusal.readOnly(reason)
        case .unchanged:
            return nil
        case .written(let read, let wrote):
            return (read, wrote)
        }
    }
}
