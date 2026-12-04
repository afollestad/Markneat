import Foundation

/// One GFM footnote definition in a definition leaf's text (`LeafContent.text`): `[^label]:` opening a line, and what
/// it says up to the line the next one opens, or the text's end.
struct FootnoteDefinition: Sendable, Equatable {
    /// The label as written, between `[^` and `]`.
    let label: Substring
    /// The line's up to three spaces, `[^label]:`, and the spaces and tabs after it.
    let opening: Range<String.Index>
    /// What follows the opening, through the line ending before the next definition's line.
    let body: Substring
}

/// Reads footnote definitions as cmark-gfm does with its footnote option on (`_scan_footnote_definition`), which the
/// document parse leaves off (`CMark.swift`): a line opening, past up to three spaces, with `[^`, a label of anything but
/// `]`, spaces, tabs and line endings, then `]:`. One opens a definition wherever it starts a line, the one before it
/// ending there. Lines end as `SourceBuffer`'s do: LF, CR LF, or a lone CR.
///
/// Unlike cmark, a line indented four or more columns opens none: such a line carries on the note before it
/// (`BlockWalker+Footnotes.swift`), and cmark, taking the note's indent off, opens a definition there nested in the note,
/// which Markneat's one leaf per note doesn't.
///
/// `BlockWalker.startsFootnoteDefinition` reads leaves' kinds more loosely (a label may hold a space there), so a leaf of
/// footnote kind can define nothing here; it then shows and saves as written.
enum FootnoteReader {
    /// Every definition in `text`, in order. Text before the first is none of theirs.
    static func definitions(in text: String) -> [FootnoteDefinition] {
        let bytes = Array(text.utf8)
        let utf8 = text.utf8
        let index = { (offset: Int) in utf8.index(utf8.startIndex, offsetBy: offset) }
        let openings = openings(in: bytes)
        return openings.indices.map { position in
            let opening = openings[position]
            // A definition ends where the next one's line starts: an opening starts at its line's start.
            let end = position + 1 < openings.count ? index(openings[position + 1].range.lowerBound) : text.endIndex
            return FootnoteDefinition(
                label: text[index(opening.label.lowerBound)..<index(opening.label.upperBound)],
                opening: index(opening.range.lowerBound)..<index(opening.range.upperBound),
                body: text[index(opening.range.upperBound)..<end]
            )
        }
    }

    /// The labels, as written, of the definitions in `bytes`, a definition leaf's text, or its source lines where they
    /// carry no container prefixes: slices of `bytes`, so comparing a leaf's before and after an edit makes no strings.
    static func labels(in bytes: ArraySlice<UInt8>) -> [ArraySlice<UInt8>] {
        openings(in: bytes).map { bytes[$0.label] }
    }

    /// Whether `line`, one line's bytes, opens a definition.
    static func opensDefinition(_ line: ArraySlice<UInt8>) -> Bool {
        opening(in: line, line: line.startIndex..<line.endIndex) != nil
    }

    /// The label of the last definition `bytes` opens, as written.
    static func lastLabel(in bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        openings(in: bytes).last.map { bytes[$0.label] }
    }

    /// Where the first `count` lines of `bytes` end, past their line endings.
    static func end<Bytes: RandomAccessCollection<UInt8>>(ofLines count: Int, in bytes: Bytes) -> Int where Bytes.Index == Int {
        var end = bytes.startIndex
        for _ in 0..<count where end < bytes.endIndex {
            end = lineEnd(from: end, in: bytes)
        }
        return end
    }

    /// Whether `bytes` hold `[^` anywhere, which every footnote definition opens with: most link definition leaves don't.
    static func mayHoldDefinition(_ bytes: ArraySlice<UInt8>) -> Bool {
        bytes.withUnsafeBufferPointer { buffer in
            guard let start = buffer.baseAddress else {
                return false
            }
            var cursor = start
            let end = start + buffer.count
            while cursor < end, let found = memchr(cursor, Int32(UInt8(ascii: "^")), end - cursor) {
                let caret = UnsafePointer(found.assumingMemoryBound(to: UInt8.self))
                if caret > start, (caret - 1).pointee == UInt8(ascii: "[") {
                    return true
                }
                cursor = caret + 1
            }
            return false
        }
    }

    private static func openings<Bytes: RandomAccessCollection<UInt8>>(in bytes: Bytes) -> [Opening] where Bytes.Index == Int {
        var found: [Opening] = []
        var lineStart = bytes.startIndex
        while lineStart < bytes.endIndex {
            let lineEnd = lineEnd(from: lineStart, in: bytes)
            if let opening = opening(in: bytes, line: lineStart..<lineEnd) {
                found.append(opening)
            }
            lineStart = lineEnd
        }
        return found
    }

    /// Past the line ending of the line starting at `start`.
    private static func lineEnd<Bytes: RandomAccessCollection<UInt8>>(from start: Int, in bytes: Bytes) -> Int where Bytes.Index == Int {
        guard let end = bytes[start...].firstIndex(where: { $0 == 10 || $0 == 13 }) else {
            return bytes.endIndex
        }
        return bytes[end] == 13 && end + 1 < bytes.endIndex && bytes[end + 1] == 10 ? end + 2 : end + 1
    }

    /// The definition `line` opens, if it opens one.
    private static func opening<Bytes: RandomAccessCollection<UInt8>>(in bytes: Bytes, line: Range<Int>) -> Opening? where Bytes.Index == Int {
        var index = line.lowerBound
        while index < line.upperBound, index - line.lowerBound < 3, bytes[index] == UInt8(ascii: " ") {
            index += 1
        }
        guard index + 1 < line.upperBound, bytes[index] == UInt8(ascii: "["), bytes[index + 1] == UInt8(ascii: "^") else {
            return nil
        }
        let labelStart = index + 2
        var labelEnd = labelStart
        while labelEnd < line.upperBound, !isLabelEnd(bytes[labelEnd]) {
            labelEnd += 1
        }
        guard labelEnd > labelStart, labelEnd + 1 < line.upperBound, bytes[labelEnd] == UInt8(ascii: "]"),
              bytes[labelEnd + 1] == UInt8(ascii: ":") else {
            return nil
        }
        var end = labelEnd + 2
        while end < line.upperBound, bytes[end] == UInt8(ascii: " ") || bytes[end] == UInt8(ascii: "\t") {
            end += 1
        }
        return Opening(range: line.lowerBound..<end, label: labelStart..<labelEnd)
    }

    /// Bytes a definition's label can't hold. (cmark reads a NUL as U+FFFD before it scans, so one can.)
    private static func isLabelEnd(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "]") || byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    /// Where a definition opens in a run of bytes: its opening and its label's bytes.
    private struct Opening {
        let range: Range<Int>
        let label: Range<Int>
    }
}
