import Foundation

/// Positions in a leaf's content as source bytes, and back, for carrying a caret between the rendered view and source
/// mode. Each content line maps to its source line through `ContentExtractor`'s line origins, past the container
/// prefixes and leaf syntax it strips; inline text maps to its content through the top-level run (`InlineOrigin`)
/// holding it, character by character, skipping the run's markup.
extension MarkdownDocument {
    /// The source byte `position` stands at, or `nil` when its leaf no longer points into the source (an edit since). A
    /// leaf that writes nothing at the end (`unwrittenStart`: the editor's paragraph for the caret there) stands at the
    /// source's end.
    public func sourceOffset(of position: DocumentPosition) -> Int? {
        guard position.index >= 0, position.index < leaves.count else {
            return nil
        }
        guard let map = LeafSourceMap(leaves[position.index], in: self) else {
            return position.index >= unwrittenStart ? source.bytes.count : nil
        }
        return map.source(ofContent: map.content(ofDisplay: position.offset))
    }

    /// The position the source byte `offset` stands at: in the last leaf starting at or before it, as far into that
    /// leaf's content as the byte is, or at the source's end, in the first leaf that writes nothing there. `nil` when no
    /// leaf there points into the source.
    public func position(atSourceOffset offset: Int) -> DocumentPosition? {
        let unwritten = unwrittenStart
        if unwritten < leaves.count, offset >= source.bytes.count {
            return DocumentPosition(index: unwritten, offset: 0)
        }
        guard let index = leafIndex(atSourceOffset: offset, before: unwritten), let map = LeafSourceMap(leaves[index], in: self) else {
            return nil
        }
        return DocumentPosition(index: index, offset: map.display(ofContent: map.content(ofSource: offset)))
    }

    /// The last leaf before `end` whose source starts at or before `offset`, by binary search over leaves in source
    /// order; a leaf with no source of its own (an edit since) ends the search where it's found, so the leaves that write
    /// nothing at the end, which have none, are left out.
    private func leafIndex(atSourceOffset offset: Int, before end: Int) -> Int? {
        var low = 0
        var high = end - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            guard case .source(let range) = leaves[middle].body else {
                return found ?? middle
            }
            if range.lowerBound <= offset {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found ?? (end == 0 ? nil : 0)
    }
}

/// One clean leaf's content against its source and its displayed text.
private struct LeafSourceMap {
    /// The leaf's source lines.
    let range: Range<Int>
    let extracted: ExtractedContent
    /// Where each content line starts in `extracted.text`.
    let lineStarts: [Int]
    let display: Display

    /// How the displayed text stands against the content.
    enum Display {
        /// A text block's text is its content, byte for byte.
        case same(String)
        /// Inline text, against the content run by run.
        case inline(InlineMap)
        /// No text (a table row, a divider): every offset is the leaf's start.
        case none
    }

    init?(_ leaf: Leaf, in document: MarkdownDocument) {
        guard case .source(let range) = leaf.body else {
            return nil
        }
        self.range = range
        let extracted = ContentExtractor(source: document.source).extract(kind: leaf.kind, containers: leaf.containers, range: range)
        self.extracted = extracted
        var starts = [0]
        for (index, byte) in extracted.text.enumerated() where byte == 10 {
            starts.append(index + 1)
        }
        lineStarts = starts
        switch LeafContentReader.content(of: leaf, in: document) {
        case .inline(let inline):
            display = .inline(InlineMap(inline, content: extracted.text))
        case .text(let text):
            display = .same(text)
        case .cells, .none:
            display = .none
        }
    }

    // MARK: Display ↔ content

    func content(ofDisplay offset: Int) -> Int {
        switch display {
        case .same(let text):
            let utf16 = text.utf16
            var index = utf16.index(utf16.startIndex, offsetBy: min(max(offset, 0), utf16.count))
            while index > utf16.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
                index = utf16.index(before: index)
            }
            return text.utf8.distance(from: text.utf8.startIndex, to: index)
        case .inline(let map):
            return map.content(ofDisplay: offset)
        case .none:
            return 0
        }
    }

    func display(ofContent byte: Int) -> Int {
        switch display {
        case .same(let text):
            let utf8 = text.utf8
            var index = utf8.index(utf8.startIndex, offsetBy: min(max(byte, 0), utf8.count))
            while index > utf8.startIndex, index.samePosition(in: text.unicodeScalars) == nil {
                index = utf8.index(before: index)
            }
            return text.utf16.distance(from: text.utf16.startIndex, to: index)
        case .inline(let map):
            return map.display(ofContent: byte)
        case .none:
            return 0
        }
    }

    // MARK: Content ↔ source

    /// The source byte a content byte stands at: the same column of its line, past that line's prefixes, and past any
    /// spaces standing in for a split tab, which have no byte of their own.
    func source(ofContent byte: Int) -> Int {
        guard !extracted.lineOrigins.isEmpty else {
            return range.lowerBound
        }
        let line = min((lineStarts.lastIndex { $0 <= byte } ?? 0), extracted.lineOrigins.count - 1)
        let column = max(byte - lineStarts[line] - padding(of: line), 0)
        return min(extracted.lineOrigins[line] + column, range.upperBound)
    }

    /// The content byte a source byte stands at: the same column of its line, or the nearest end of the line's content
    /// when the byte is in a prefix or a line ending.
    func content(ofSource offset: Int) -> Int {
        guard let line = extracted.lineOrigins.lastIndex(where: { $0 <= offset }), line < lineStarts.count else {
            return 0
        }
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : extracted.text.count
        return min(lineStarts[line] + padding(of: line) + offset - extracted.lineOrigins[line], end)
    }

    private func padding(of line: Int) -> Int {
        line < extracted.linePaddings.count ? extracted.linePaddings[line] : 0
    }
}

/// Inline text against its content: each top-level run's displayed characters matched, in order, to the content
/// characters that show them, the run's markup passed over.
private struct InlineMap {
    let display: [Scalar]
    let content: [Scalar]
    let contentLength: Int
    /// The origins' display ranges against the content scalars their source covers, in order (the origins partition
    /// the content). Without origins, the whole text is one run.
    let runs: [Run]
    /// For each display scalar, the content scalar it was matched to, or `nil` where none was (markup it replaced, such
    /// as an entity).
    let matches: [Int?]

    struct Scalar {
        let value: UInt32
        /// Its offset in UTF-16 units (display) or UTF-8 bytes (content).
        let offset: Int
    }

    struct Run {
        let display: Range<Int>
        let content: Range<Int>
    }

    init(_ inline: InlineContent, content bytes: [UInt8]) {
        display = Self.scalars(ofUTF16: Array(inline.text.utf16))
        content = Self.scalars(ofUTF8: bytes)
        contentLength = bytes.count
        runs = Self.runs(of: inline, display: display, content: content)
        var matches = [Int?](repeating: nil, count: display.count)
        for run in runs {
            Self.align(run, display: display, content: content, into: &matches)
        }
        self.matches = matches
    }

    /// The content byte the display offset (UTF-16) stands at: a run's first character maps to the run's start, before
    /// its opening markup; any other to its matched character.
    func content(ofDisplay offset: Int) -> Int {
        guard let index = display.firstIndex(where: { $0.offset >= offset }),
              let run = runs.first(where: { $0.display.contains(index) }) else {
            return contentLength
        }
        if index == run.display.lowerBound {
            return byte(ofScalar: run.content.lowerBound)
        }
        if let match = matches[index] {
            return content[match].offset
        }
        // Unmatched: just past the last character before it that was.
        let previous = (run.display.lowerBound..<index).reversed().first { matches[$0] != nil }
        return previous.flatMap { matches[$0] }.map { byte(ofScalar: $0 + 1) } ?? byte(ofScalar: run.content.lowerBound)
    }

    /// The display offset (UTF-16) the content byte stands at: before the first character matched at or after it in
    /// its run, or at the run's end when it's in the run's closing markup.
    func display(ofContent byte: Int) -> Int {
        let scalar = content.firstIndex { $0.offset >= byte } ?? content.count
        guard let run = runs.first(where: { $0.content.contains(scalar) }) else {
            return displayOffset(ofScalar: display.count)
        }
        if scalar == run.content.lowerBound {
            return displayOffset(ofScalar: run.display.lowerBound)
        }
        let after = run.display.first { (matches[$0] ?? -1) >= scalar }
        return displayOffset(ofScalar: after ?? run.display.upperBound)
    }

    private func byte(ofScalar index: Int) -> Int {
        index < content.count ? content[index].offset : contentLength
    }

    private func displayOffset(ofScalar index: Int) -> Int {
        if index < display.count {
            return display[index].offset
        }
        return display.last.map { $0.offset + ($0.value > 0xFFFF ? 2 : 1) } ?? 0
    }

    /// Each origin's display range and the content bytes its source covers, as scalar ranges, found in one pass: both
    /// advance in order.
    private static func runs(of inline: InlineContent, display: [Scalar], content: [Scalar]) -> [Run] {
        guard !inline.origins.isEmpty else {
            return [Run(display: 0..<display.count, content: 0..<content.count)]
        }
        var runs: [Run] = []
        var byte = 0
        var displayCursor = 0
        var contentCursor = 0
        func advance(_ cursor: inout Int, in scalars: [Scalar], to offset: Int) {
            while cursor < scalars.count, scalars[cursor].offset < offset {
                cursor += 1
            }
        }
        for origin in inline.origins {
            advance(&displayCursor, in: display, to: origin.displayRange.lowerBound)
            advance(&contentCursor, in: content, to: byte)
            let displayStart = displayCursor
            let contentStart = contentCursor
            byte += origin.source.utf8.count
            advance(&displayCursor, in: display, to: origin.displayRange.upperBound)
            advance(&contentCursor, in: content, to: byte)
            runs.append(Run(display: displayStart..<displayCursor, content: contentStart..<contentCursor))
        }
        return runs
    }

    /// Matches each display character of `run` to the next content character that could have shown it, in order,
    /// looking a bounded way ahead: markup in between is passed over, and a character with no match (an entity's
    /// result) stays unmatched without moving the search.
    private static func align(_ run: Run, display: [Scalar], content: [Scalar], into matches: inout [Int?]) {
        var cursor = run.content.lowerBound
        for index in run.display {
            let limit = min(run.content.upperBound, cursor + 4_096)
            var candidate = cursor
            while candidate < limit, !shows(display[index].value, content[candidate].value) {
                candidate += 1
            }
            if candidate < limit {
                matches[index] = candidate
                cursor = candidate + 1
            }
        }
    }

    /// Whether a content character can be the source of a displayed one: itself, or the line ending a soft break
    /// (shown as a space) or a hard break (U+2028) stands for, or the opening of an image (U+FFFC).
    private static func shows(_ shown: UInt32, _ source: UInt32) -> Bool {
        if shown == source {
            return true
        }
        switch shown {
        case 0x20, 0x2028:
            return source == 0x0A
        case 0xFFFC:
            return source == 0x21 || source == 0x3C
        default:
            return false
        }
    }

    private static func scalars(ofUTF8 bytes: [UInt8]) -> [Scalar] {
        var result: [Scalar] = []
        var offset = 0
        for scalar in String(utf8: bytes).unicodeScalars {
            result.append(Scalar(value: scalar.value, offset: offset))
            offset += UTF8.width(scalar)
        }
        return result
    }

    private static func scalars(ofUTF16 units: [UInt16]) -> [Scalar] {
        var result: [Scalar] = []
        var offset = 0
        for scalar in String(decoding: units, as: UTF16.self).unicodeScalars {
            result.append(Scalar(value: scalar.value, offset: offset))
            offset += UTF16.width(scalar)
        }
        return result
    }
}
