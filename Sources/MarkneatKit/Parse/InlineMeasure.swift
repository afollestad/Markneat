import cmark_gfm
import Foundation

/// Measures a block's display length and word count straight from cmark's inline nodes, without building
/// `InlineContent`, so parsing a 100 MB file doesn't allocate inline structures for blocks nobody has looked at yet.
///
/// The counts follow `InlineParser`'s display text closely; when a block is later parsed for display, its exact summary
/// replaces this estimate.
enum InlineMeasure {
    static func measure(_ node: CMarkNode) -> LeafSummary {
        let children = node.children
        // HTML tags show only when unmatched, as `InlineBuilder` pairs them.
        let pairs = InlineBuilder.htmlPairs(children)
        let paired = Set(pairs.keys).union(pairs.values)
        var summary = LeafSummary.zero
        for (index, child) in children.enumerated() where !paired.contains(index) {
            summary += measureInline(child)
        }
        if node.typeName == "table_row" || node.typeName == "table_header" {
            // `PlainTextProjection` separates cells.
            summary.displayLength += max(children.count - 1, 0) * PlainTextProjection.cellSeparator.utf16.count
        }
        return summary
    }

    static func measureText(_ text: String, countsWords: Bool) -> LeafSummary {
        LeafSummary(displayLength: text.utf16.count, words: countsWords ? countWords(in: text.utf8) : 0)
    }

    private static func measureInline(_ node: CMarkNode) -> LeafSummary {
        switch node.type {
        case CMARK_NODE_TEXT, CMARK_NODE_CODE:
            return measureText(node.literal, countsWords: true)
        case CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK:
            return LeafSummary(displayLength: 1, words: 0)
        case CMARK_NODE_IMAGE:
            return LeafSummary(displayLength: 1, words: 0)
        case CMARK_NODE_HTML_INLINE:
            // Only `<br>` and `<img>` show as one character; any other unpaired tag shows as written.
            guard let tag = HTMLTag(node.literal.trimmingCharacters(in: .whitespacesAndNewlines)), !tag.isClosing,
                  tag.name == "br" || tag.name == "img" else {
                return measureText(node.literal, countsWords: false)
            }
            return LeafSummary(displayLength: 1, words: 0)
        default:
            if node.isBlock && node.typeName != "table_row" && node.typeName != "table_cell" {
                return .zero
            }
            return measure(node)
        }
    }

    /// Counts runs of letters and digits; any byte at or above 0x80 counts as a letter, so non-Latin words count too.
    static func countWords<S: Sequence>(in utf8: S) -> Int where S.Element == UInt8 {
        var count = 0
        var inWord = false
        for byte in utf8 {
            let isWordByte = byte >= 0x80
                || (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
                || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
                || byte == UInt8(ascii: "'")
            if isWordByte, !inWord {
                count += 1
            }
            inWord = isWordByte
        }
        return count
    }
}
