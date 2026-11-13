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
            let title = text.text(ofLeaf: index)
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
    /// from there, since an edit above it moves it a few places.
    public static func leaf(of id: BlockID, near leaf: Int, in document: MarkdownDocument) -> Int? {
        let count = document.leaves.count
        guard count > 0 else {
            return nil
        }
        let start = min(max(leaf, 0), count - 1)
        for distance in 0..<count {
            let below = start + distance
            let above = start - distance
            if below < count, document.leaves[below].id == id {
                return below
            }
            if distance > 0, above >= 0, document.leaves[above].id == id {
                return above
            }
            if below >= count - 1, above <= 0 {
                break
            }
        }
        return nil
    }

    /// The words in `document`'s prose (code isn't counted), from the leaves' summaries: no text is read.
    public static func wordCount(of document: MarkdownDocument) -> Int {
        document.leaves.summary.words
    }

    /// The words between `start` and `end`, wherever they are: the leaves wholly between from their summaries, so a
    /// selection of a whole 100 MB document costs as little as one of a line; the leaves at either end from their
    /// text. A word cut by either end counts.
    public static func wordCount(of document: MarkdownDocument, from start: DocumentPosition, to end: DocumentPosition) -> Int {
        let (lower, upper) = start <= end ? (start, end) : (end, start)
        guard lower.index >= 0, upper.index < document.leaves.count else {
            return 0
        }
        if lower.index == upper.index {
            return words(inLeaf: lower.index, of: document, from: lower.offset, to: upper.offset)
        }
        let between = upper.index > lower.index + 1
            ? document.leaves.prefixSummary(upTo: upper.index).words - document.leaves.prefixSummary(upTo: lower.index + 1).words
            : 0
        return words(inLeaf: lower.index, of: document, from: lower.offset, to: nil) + between
            + words(inLeaf: upper.index, of: document, from: 0, to: upper.offset)
    }

    /// The words in part of a leaf's text (to its end when `upper` is `nil`); none in a leaf whose summary doesn't
    /// count words (code), so a selection's count agrees with the document's.
    private static func words(inLeaf index: Int, of document: MarkdownDocument, from lower: Int, to upper: Int?) -> Int {
        // Only prose is read: a code block's text can run to megabytes, and none of it counts.
        switch document.leaves[index].kind {
        case .paragraph, .heading, .tableRow:
            break
        case .code, .thematicBreak, .htmlBlock, .raw, .frontMatter, .empty:
            return 0
        }
        let content = document.content(at: index)
        switch content {
        case .inline, .cells:
            let units = Array(PlainTextProjection.text(of: content).utf16)
            let start = min(max(lower, 0), units.count)
            let end = min(max(upper ?? units.count, start), units.count)
            return InlineMeasure.countWords(in: String(decoding: units[start..<end], as: UTF16.self).utf8)
        case .text, .none:
            return 0
        }
    }
}
