import cmark_gfm
import Foundation

/// Measures a block's display length and word count straight from cmark's inline nodes, without building
/// `InlineContent`, so parsing a 100 MB file doesn't allocate inline structures for blocks nobody has looked at yet.
///
/// The counts follow `InlineParser`'s display text closely; once a block is edited, a definition it names changes, or a
/// save writes it as blanks it reads back without, its summary is measured from its content instead
/// (`MarkdownDocument.summary(of:)`).
enum InlineMeasure {
    /// Reads each child once (`CMarkNode.firstChild`), setting aside its inline HTML, whose tags show only when unmatched
    /// or matched around nothing (as `InlineBuilder` pairs them), which isn't known until all are seen. `written` gives a
    /// node's source on one line, as written, or `nil`: a link cmark resolved through a footnote's definition shows as
    /// written.
    static func measure(_ node: CMarkNode, written: (CMarkNode) -> ArraySlice<UInt8>? = { _ in nil }) -> LeafSummary {
        var summary = LeafSummary.zero
        var count = 0
        var html: [(node: CMarkNode, at: Int)] = []
        var child = node.firstChild
        while let current = child {
            if current.type == CMARK_NODE_HTML_INLINE {
                html.append((current, summary.displayLength))
            } else {
                summary += measureInline(current, written: written)
            }
            count += 1
            child = current.next
        }
        summary += measureShown(html, written: written)
        if node.typeName == "table_row" || node.typeName == "table_header" {
            // `PlainTextProjection` separates cells.
            summary.displayLength += max(count - 1, 0) * PlainTextProjection.cellSeparator.utf16.count
        }
        return summary
    }

    /// The tags of `html` (a block's inline HTML, each with how much of the other children's text comes before it) that
    /// show, as `InlineBuilder` shows them: unmatched ones, and both of a pair around nothing (an `<a name>` anchor), as
    /// written. A pair holding no text, only such an anchor (`<b><a name="x"></a></b>`), holds the anchor's tags.
    private static func measureShown(_ html: [(node: CMarkNode, at: Int)], written: (CMarkNode) -> ArraySlice<UInt8>?) -> LeafSummary {
        guard !html.isEmpty else {
            return .zero
        }
        // Pairing looks only at inline HTML, so the tags alone pair as they would among every child.
        let pairs = InlineBuilder.htmlPairs(html.map(\.node))
        // By close tag: where its open tag stands in the text shown, and the open tag.
        var opened: [Int: (start: Int, node: CMarkNode)] = [:]
        var shown = LeafSummary.zero
        for (index, tag) in html.enumerated() {
            let here = tag.at + shown.displayLength
            if let close = pairs[index] {
                opened[close] = (here, tag.node)
            } else if let open = opened.removeValue(forKey: index) {
                if open.start == here {
                    shown += measureText(open.node.literal, countsWords: false) + measureText(tag.node.literal, countsWords: false)
                }
            } else {
                shown += measureInline(tag.node, written: written)
            }
        }
        return shown
    }

    static func measureText(_ text: String, countsWords: Bool) -> LeafSummary {
        LeafSummary(displayLength: text.utf16.count, words: countsWords ? countWords(in: text.utf8) : 0, breaks: countBreaks(in: text))
    }

    static func measureText(_ text: String, wordText: String) -> LeafSummary {
        var summary = measureText(text, countsWords: false)
        summary.words = countWords(in: wordText.utf8)
        return summary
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

    private static func measureInline(_ node: CMarkNode, written: (CMarkNode) -> ArraySlice<UInt8>?) -> LeafSummary {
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
        case CMARK_NODE_LINK, CMARK_NODE_IMAGE:
            // cmark, its footnotes off, reads `[^label]: x` as a reference definition and links `[^label]` (or `[ ^label]`,
            // labels comparing past blanks) to it, which stays unresolved (`ReferenceTable.add`): its text shows, in its
            // brackets (`!` before an image's), with the label after them as written. Never an address GFM links
            // (`https://x.com[^1]`, linked whole), whose place cmark gives as an offset into the paragraph, not its line, so
            // other bytes can read as a reference. A leaf naming a note defined, or a key a link's definition takes, is
            // measured again once the labels are read (`MarkdownDocument.remeasureFootnoteReferences(stop:)`).
            let opener = node.type == CMARK_NODE_IMAGE ? [UInt8(ascii: "!"), UInt8(ascii: "[")] : [UInt8(ascii: "[")]
            if let bytes = written(node), bytes.starts(with: opener), let reference = reference(bytes),
               reference.label.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == UInt8(ascii: "^"), !isAddress(node) {
                let opening = LeafSummary(displayLength: opener.count, words: 0)
                return opening + measure(node, written: written) + measureText(String(utf8: bytes[reference.textEnd...]), countsWords: true)
            }
            // A link with no text (`[](#top)`) shows as written (`InlineBuilder.wrap`), as far as its place reads it.
            if node.type == CMARK_NODE_LINK, node.firstChild == nil {
                return written(node).flatMap { $0.first == UInt8(ascii: "[") ? measureText(String(utf8: $0), countsWords: false) : nil } ?? .zero
            }
            return node.type == CMARK_NODE_IMAGE ? LeafSummary(displayLength: 1, words: 0) : measure(node, written: written)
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
            return measure(node, written: written)
        }
    }

    /// Whether `node` is a link GFM's autolink extension made of an address in the text: its one text child is its
    /// destination, or the destination less the `http://` or `mailto:` the extension puts before a `www.` link or an
    /// email address.
    private static func isAddress(_ node: CMarkNode) -> Bool {
        guard node.type == CMARK_NODE_LINK, let child = node.firstChild, child.next == nil, child.type == CMARK_NODE_TEXT else {
            return false
        }
        let (text, url) = (child.literal, node.url)
        return url == text || url == "http://" + text || url == "mailto:" + text
    }

    /// The label a link or image written as `bytes` names a definition by, when it's written as a reference, and where
    /// its text's brackets close: `[text][label]`, `[label][]` (the label is the text), or `[label]`, the label holding
    /// no unescaped bracket. `nil` for an inline link, which ends in its destination's `)`. `InlineBuilder` reads a
    /// label from a link's source (`referenceLabel(in:)`); this reads bytes, as the parse does, without a string.
    static func reference(_ bytes: ArraySlice<UInt8>) -> (label: ArraySlice<UInt8>, textEnd: Int)? {
        let open = UInt8(ascii: "["), close = UInt8(ascii: "]")
        func opening(before end: Int) -> Int? {
            var index = end - 1
            while index >= bytes.startIndex {
                let escaped = index > bytes.startIndex && bytes[index - 1] == UInt8(ascii: "\\")
                if bytes[index] == open, !escaped {
                    return index
                }
                index -= 1
            }
            return nil
        }
        guard bytes.last == close, let last = opening(before: bytes.endIndex - 1) else {
            return nil
        }
        let label = bytes[(last + 1)..<(bytes.endIndex - 1)]
        guard last > bytes.startIndex, bytes[last - 1] == close else {
            return (label, bytes.endIndex - 1)
        }
        guard label.isEmpty else {
            return (label, last - 1)
        }
        guard let first = opening(before: last - 1) else {
            return nil
        }
        return (bytes[(first + 1)..<(last - 1)], last - 1)
    }

    /// Counts runs of letters and digits; any byte at or above 0x80 counts as a letter, so non-Latin words count too, but
    /// for a hard break's U+2028 and an image's or footnote marker's U+FFFC in a leaf's text (`InlineContent`), which
    /// part words as a parse's count does: otherwise an edit made "one⏎two" one word, and a break after "end." another.
    /// Bytes in contiguous memory (a native string's) are read straight from it, much faster than through an iterator.
    static func countWords<S: Sequence>(in utf8: S) -> Int where S.Element == UInt8 {
        utf8.withContiguousStorageIfAvailable { countWords(inBytes: $0) }
            ?? Array(utf8).withUnsafeBufferPointer { countWords(inBytes: $0) }
    }

    private static func countWords(inBytes bytes: UnsafeBufferPointer<UInt8>) -> Int {
        var count = 0
        var inWord = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0xE2 || byte == 0xEF, index + 2 < bytes.count, isStandIn(byte, bytes[index + 1], bytes[index + 2]) {
                inWord = false
                index += 3
                continue
            }
            index += 1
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

    /// Whether three bytes are U+2028 or U+FFFC in UTF-8.
    private static func isStandIn(_ first: UInt8, _ second: UInt8, _ third: UInt8) -> Bool {
        (first == 0xE2 && second == 0x80 && third == 0xA8) || (first == 0xEF && second == 0xBF && third == 0xBC)
    }
}
