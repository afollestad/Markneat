import Foundation
import Synchronization

/// The last very long paragraph or heading parsed ahead of an edit (`MarkdownDocument.readAhead(ofLeaf:)`) or by a save's
/// check, whose content the next edit starts from: parsing 10 MB takes some 240 ms, which that key would wait for.
///
/// Shared by a document's copies and the documents its saves give, so what was read for the view's document is there for
/// the session's, unless the save wrote the paragraph otherwise (a new list number or `>`). An entry is found by
/// everything its content was read from, never by its leaf's identity or place, so none can stand in for a leaf that
/// reads otherwise.
final class ParsedContentCache: Sendable {
    struct Entry: Sendable {
        let kind: LeafKind
        let containers: ContainerPath
        let bytes: ArraySlice<UInt8>
        let references: ReferenceTable
        let content: LeafContent
        /// `content`'s, counted (`MarkdownDocument.summary(of:)`).
        let summary: LeafSummary
    }

    /// Leaves of fewer source bytes aren't kept.
    let minimumBytes: Int
    private let entry = Mutex<Entry?>(nil)

    init(minimumBytes: Int = MarkdownParser.largeParagraphBytes) {
        self.minimumBytes = minimumBytes
    }

    func store(_ new: Entry) {
        // What it replaces is freed past the lock, which a keystroke may be waiting on.
        let old = entry.withLock { entry in
            defer { entry = new }
            return entry
        }
        withExtendedLifetime(old) {}
    }

    func removeAll() -> Entry? {
        entry.withLock { $0.take() }
    }

    func entry(kind: LeafKind, containers: ContainerPath, bytes: ArraySlice<UInt8>, references: ReferenceTable) -> Entry? {
        guard let entry = entry.withLock({ $0 }), entry.kind == kind, entry.containers == containers,
              entry.references == references, Self.sameBytes(entry.bytes, bytes) else {
            return nil
        }
        return entry
    }

    static func sameBytes(_ first: ArraySlice<UInt8>, _ second: ArraySlice<UInt8>) -> Bool {
        first.count == second.count && first.withUnsafeBytes { one in
            second.withUnsafeBytes { other in
                one.isEmpty || one.baseAddress == other.baseAddress || memcmp(one.baseAddress, other.baseAddress, one.count) == 0
            }
        }
    }
}

extension MarkdownDocument {
    /// Whether `readAhead(ofLeaf:)` would parse leaf `index`: a paragraph or heading long enough to keep, not edited, and
    /// not kept already.
    public func wantsReadAhead(ofLeaf index: Int) -> Bool {
        let leaf = leaves[index]
        return keepableSource(of: leaf) != nil && keptContent(of: leaf) == nil
    }

    /// Parses leaf `index`, off the caller's actor, for the edit that may come next.
    @concurrent
    public func readAhead(ofLeaf index: Int) async {
        let leaf = leaves[index]
        guard !Task.isCancelled, let read = keepableSource(of: leaf), keptContent(of: leaf) == nil else {
            return
        }
        let content = LeafContentReader.content(of: leaf, in: self)
        let summary = Self.summary(of: content)
        guard !Task.isCancelled else {
            return
        }
        keep(content, summary: summary, readFrom: read, kind: leaf.kind)
    }

    /// Lets go of what's kept for an edit, once one landed, returning it for the caller to free where that holds nothing
    /// up: it's as large as the paragraph.
    public func forgetReadAhead() -> (any Sendable)? {
        parsedContent.removeAll()
    }

    /// `leaf`'s content as a parse before read it, while that's what parsing it again would give.
    func keptContent(of leaf: Leaf) -> ParsedContentCache.Entry? {
        keepableSource(of: leaf).flatMap { read in
            parsedContent.entry(kind: leaf.kind, containers: read.containers, bytes: source.bytes[read.range], references: references)
        }
    }

    func keep(_ content: LeafContent, summary: LeafSummary, readFrom read: (range: Range<Int>, containers: ContainerPath), kind: LeafKind) {
        parsedContent.store(ParsedContentCache.Entry(
            kind: kind,
            containers: read.containers,
            bytes: source.bytes[read.range],
            references: references,
            content: content,
            summary: summary
        ))
    }

    /// The source an unedited paragraph or heading long enough to keep is read from, and the containers it's written in.
    func keepableSource(of leaf: Leaf) -> (range: Range<Int>, containers: ContainerPath)? {
        switch leaf.kind {
        case .paragraph, .heading:
            break
        default:
            return nil
        }
        guard let read = Writer.copiedLines(of: leaf), read.range.count >= parsedContent.minimumBytes else {
            return nil
        }
        return (read.range, read.prefixedFor)
    }
}
