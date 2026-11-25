import cmark_gfm
import Foundation

/// Measures a block's display length and word count straight from cmark's inline nodes, without building
/// `InlineContent`, so parsing a 100 MB file doesn't allocate inline structures for blocks nobody has looked at yet.
///
/// The counts follow `InlineParser`'s display text closely; when a block is later parsed for display, its exact summary
/// replaces this estimate.
enum InlineMeasure {
    /// Reads each child once (`CMarkNode.firstChild`), setting aside its inline HTML, whose tags show only when unmatched
    /// (as `InlineBuilder` pairs them), which isn't known until all are seen.
    static func measure(_ node: CMarkNode) -> LeafSummary {
        var summary = LeafSummary.zero
        var count = 0
        var html: [CMarkNode] = []
        var child = node.firstChild
        while let current = child {
            if current.type == CMARK_NODE_HTML_INLINE {
                html.append(current)
            } else {
                summary += measureInline(current)
            }
            count += 1
            child = current.next
        }
        // Pairing looks only at inline HTML, so the tags alone pair as they would among every child.
        let pairs = InlineBuilder.htmlPairs(html)
        let paired = Set(pairs.keys).union(pairs.values)
        for (index, tag) in html.enumerated() where !paired.contains(index) {
            summary += measureInline(tag)
        }
        if node.typeName == "table_row" || node.typeName == "table_header" {
            // `PlainTextProjection` separates cells.
            summary.displayLength += max(count - 1, 0) * PlainTextProjection.cellSeparator.utf16.count
        }
        return summary
    }

    static func measureText(_ text: String, countsWords: Bool) -> LeafSummary {
        LeafSummary(displayLength: text.utf16.count, words: countsWords ? countWords(in: text.utf8) : 0, breaks: countBreaks(in: text))
    }

    /// Counts line feeds and U+2028s (a hard break's character), the breaks `DocumentText` numbers lines at. A 100 MB code
    /// block's text is counted as it's parsed, so it's read eight bytes at a time; only a word holding U+2028's first
    /// byte is read byte by byte.
    static func countBreaks(in text: String) -> Int {
        var text = text
        return text.withUTF8 { bytes in
            let ones: UInt64 = 0x0101_0101_0101_0101
            let low: UInt64 = 0x7F7F_7F7F_7F7F_7F7F
            // 0x80 in each byte of the result where `word`'s byte is zero, and nowhere else.
            func zeroBytes(_ word: UInt64) -> UInt64 {
                ~(((word & low) &+ low) | word | low)
            }
            var count = 0
            var index = 0
            while index < bytes.count {
                if index + 8 <= bytes.count, let base = bytes.baseAddress {
                    let word = UnsafeRawPointer(base + index).loadUnaligned(as: UInt64.self)
                    if zeroBytes(word ^ (ones &* 0xE2)) == 0 {
                        count += zeroBytes(word ^ (ones &* 0x0A)).nonzeroBitCount
                        index += 8
                        continue
                    }
                }
                if bytes[index] == 0x0A {
                    count += 1
                } else if bytes[index] == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x80, bytes[index + 2] == 0xA8 {
                    count += 1
                    index += 2
                }
                index += 1
            }
            return count
        }
    }

    private static func measureInline(_ node: CMarkNode) -> LeafSummary {
        switch node.type {
        case CMARK_NODE_TEXT, CMARK_NODE_CODE:
            // A line ending gets a node of its own, but the text can hold breaks still: a literal U+2028, or an entity's
            // line feed (`&#10;`), which the view breaks a line at as it does at a hard break.
            let literal = node.literal
            return LeafSummary(displayLength: literal.utf16.count, words: countWords(in: literal.utf8), breaks: countBreaks(in: literal))
        case CMARK_NODE_SOFTBREAK:
            return LeafSummary(displayLength: 1, words: 0)
        case CMARK_NODE_LINEBREAK:
            return LeafSummary(displayLength: 1, words: 0, breaks: 1)
        case CMARK_NODE_IMAGE:
            return LeafSummary(displayLength: 1, words: 0)
        case CMARK_NODE_HTML_INLINE:
            // Only `<br>` and `<img>` show as one character; any other unpaired tag shows as written.
            guard let tag = HTMLTag(node.literal.trimmingCharacters(in: .whitespacesAndNewlines)), !tag.isClosing,
                  tag.name == "br" || tag.name == "img" else {
                return measureText(node.literal, countsWords: false)
            }
            return LeafSummary(displayLength: 1, words: 0, breaks: tag.name == "br" ? 1 : 0)
        default:
            if node.isBlock && node.typeName != "table_row" && node.typeName != "table_cell" {
                return .zero
            }
            return measure(node)
        }
    }

    /// Counts runs of letters and digits; any byte at or above 0x80 counts as a letter, so non-Latin words count too.
    /// Bytes in contiguous memory (a native string's) are read straight from it, much faster than through an iterator.
    static func countWords<S: Sequence>(in utf8: S) -> Int where S.Element == UInt8 {
        utf8.withContiguousStorageIfAvailable { countWords(inBytes: $0) } ?? countWords(inBytes: utf8)
    }

    private static func countWords<S: Sequence>(inBytes utf8: S) -> Int where S.Element == UInt8 {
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
