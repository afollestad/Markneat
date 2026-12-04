import Foundation

/// One heading in a document's outline.
public struct OutlineHeading: Sendable, Hashable, Identifiable {
    /// The heading's block, which a jump finds it by: the document can change between reading the outline and a click.
    public let id: BlockID
    /// Where its leaf was in the document the outline was read from.
    public let leaf: Int
    public let level: Int
    /// Its text, one line.
    public let title: String
}

/// A document's headings and words, as the outline inspector and the status bar show them.
public enum DocumentOutline {
    /// Every heading in `document`, in order. It looks at every leaf (a 100 MB document has millions), so the outline
    /// reads it off the main actor (`headingsInBackground(of:)`), which stops early when cancelled.
    public static func headings(of document: MarkdownDocument) -> [OutlineHeading] {
        let text = DocumentText(document)
        var headings: [OutlineHeading] = []
        for (index, leaf) in document.leaves.enumerated() {
            if index.isMultiple(of: 4_096), Task.isCancelled {
                return headings
            }
            guard case .heading(let level, _) = leaf.kind else {
                continue
            }
            // U+FFFC stands in for an image or a footnote's marker, neither of which a title can show.
            let title = text.text(ofLeaf: index)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: "\u{2028}", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            headings.append(OutlineHeading(id: leaf.id, leaf: index, level: level, title: title))
        }
        return headings
    }

    @concurrent
    public static func headingsInBackground(of document: MarkdownDocument) async -> [OutlineHeading] {
        headings(of: document)
    }

    /// Where block `id` is in `document`: at `leaf`, where it was when an outline was read, or found looking outward
    /// from there, since an edit above it moves it a few places; past a few, by one pass over the blocks in order (an
    /// identity is one block's, so that finds the same one), as a lookup for each would cost O(log n) a block.
    public static func leaf(of id: BlockID, near leaf: Int, in document: MarkdownDocument) -> Int? {
        let count = document.leaves.count
        guard count > 0 else {
            return nil
        }
        let start = min(max(leaf, 0), count - 1)
        for distance in 0...nearby {
            if start + distance < count, document.leaves[start + distance].id == id {
                return start + distance
            }
            if distance > 0, start - distance >= 0, document.leaves[start - distance].id == id {
                return start - distance
            }
        }
        return document.leaves.enumerated().first { $0.element.id == id }?.offset
    }

    /// How far either side of where a block was `leaf(of:near:in:)` looks one block at a time.
    private static let nearby = 32

    /// The words in `document`'s prose (code isn't counted), from the leaves' summaries: no text is read.
    public static func wordCount(of document: MarkdownDocument) -> Int {
        document.leaves.summary.words
    }

    /// The words between `start` and `end`, wherever they are: the leaves wholly between from their summaries, so a
    /// selection of a whole 100 MB document costs as little as one of a line; the leaves at either end from their text,
    /// a long one's kept in `cache` for the counts that follow it as a selection grows one key at a time (and let go of
    /// once neither end reads one), or a long one selected whole from its summary. A word cut by either end counts.
    public static func wordCount(
        of document: MarkdownDocument,
        from start: DocumentPosition,
        to end: DocumentPosition,
        cache: LeafTextCache? = nil
    ) -> Int {
        let (lower, upper) = start <= end ? (start, end) : (end, start)
        guard lower.index >= 0, upper.index < document.leaves.count else {
            return 0
        }
        var reader = LeafReader(document: document, cache: cache)
        defer {
            if !reader.readLongLeaf {
                cache?.removeAll()
            }
        }
        if lower.index == upper.index {
            return words(inLeaf: lower.index, from: lower.offset, to: upper.offset, reading: &reader)
        }
        let between = upper.index > lower.index + 1
            ? document.leaves.prefixSummary(upTo: upper.index).words - document.leaves.prefixSummary(upTo: lower.index + 1).words
            : 0
        return words(inLeaf: lower.index, from: lower.offset, to: nil, reading: &reader) + between
            + words(inLeaf: upper.index, from: 0, to: upper.offset, reading: &reader)
    }

    /// The words in part of a leaf's text, to its end when `upper` is `nil` or reaches its length; none in a leaf whose
    /// summary doesn't count words (code), so a selection's count agrees with the document's.
    private static func words(inLeaf index: Int, from lower: Int, to upper: Int?, reading reader: inout LeafReader) -> Int {
        let leaf = reader.document.leaves[index]
        let length = leaf.summary.displayLength
        let isLong = length >= LeafTextCache.threshold
        // `nil` to the end: blocks selected whole end at the summary's length, which a parse-time estimate can make short.
        let end = upper.flatMap { $0 < length ? $0 : nil }
        // None of it (a selection ending at a block's start, or starting at its end), so none of it read.
        if let end, end <= lower {
            return 0
        }
        if end == nil, lower >= length {
            return 0
        }
        // A long one whole (blocks selected whole, ⌘A in one long block) from its summary, no text read. A short one's
        // text is read whole too: a parse's summary counts a word with `**` inside it as more than one, which would make
        // the count jump as a selection reached the block's end.
        if lower <= 0, end == nil, isLong {
            return leaf.summary.words
        }
        // Only prose is read: a code block's text can run to megabytes, and none of it counts.
        switch leaf.kind {
        case .paragraph, .heading, .tableRow:
            break
        case .code, .thematicBreak, .htmlBlock, .raw, .frontMatter, .empty:
            return 0
        }
        let units = reader.units(ofLeaf: index)
        let start = min(max(lower, 0), units.count)
        let stop = min(max(end ?? units.count, start), units.count)
        return InlineMeasure.countWords(in: String(decoding: units[start..<stop], as: UTF16.self).utf8)
    }
}

/// A selection's ends' text, a long leaf's through the cache, noting whether one was read (the cache is let go of
/// otherwise).
///
/// The text is the leaf's projection as it shows, its words as counted (`LeafContentReader.wordText(of:in:)`), not
/// `DocumentText`'s, which is cut to the summary's length: where the parse-time estimate (`InlineMeasure`) measured it
/// short, a count reading it would drop the leaf's last words.
private struct LeafReader {
    let document: MarkdownDocument
    let cache: LeafTextCache?
    private(set) var readLongLeaf = false

    init(document: MarkdownDocument, cache: LeafTextCache?) {
        self.document = document
        self.cache = cache
    }

    mutating func units(ofLeaf index: Int) -> [UInt16] {
        let read = { [document] in Array(LeafContentReader.wordText(of: document.leaves[index], in: document).utf16) }
        guard let cache, document.leaves[index].summary.displayLength >= LeafTextCache.threshold else {
            return read()
        }
        readLongLeaf = true
        return cache.units(ofLeaf: index, reading: read)
    }
}
