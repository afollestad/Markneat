import Foundation

/// A leaf's own text: its source lines with container prefixes (`> `, list indentation) and the leaf's syntax (heading
/// markers, code fences) removed.
struct ExtractedContent: Equatable {
    /// The content, lines joined with `\n`.
    var text: [UInt8]
    /// For each content line, the `SourceBuffer` offset of its first source byte. Spaces standing in for a tab that a
    /// prefix only partly consumed come before it in `text`.
    var lineOrigins: [Int]
    /// For each content line, how many of those spaces start it: content bytes with no source byte of their own.
    var linePaddings: [Int] = []
}

/// Extracts leaf content from source lines by matching container prefixes the way cmark does, so the text matches
/// what cmark itself parsed as the block's content.
struct ContentExtractor {
    let source: SourceBuffer

    func extract(kind: LeafKind, containers: ContainerPath, range: Range<Int>) -> ExtractedContent {
        let lines = linesIn(range)
        switch kind {
        case .paragraph, .tableRow:
            return collect(lines, containers: containers) { cursor, _ in cursor.skipWhitespace() }
        case .heading(_, .setext):
            return collect(lines.dropLast(), containers: containers) { cursor, _ in cursor.skipWhitespace() }
        case .heading(_, .atx):
            return atxHeading(lines.first, containers: containers)
        case .code(.fenced(let character, let length, _)):
            return fencedCode(lines, containers: containers, fence: (character, length))
        case .code(.indented):
            return collect(lines, containers: containers) { cursor, _ in cursor.advance(columns: min(4, cursor.indent)) }
        default:
            return collect(lines, containers: containers) { _, _ in }
        }
    }

    /// The lines at `range` as more of a leaf of raw text (a footnote's) whose first line comes before them: each line's
    /// text past its containers' prefixes, as `extract` reads a raw leaf's lines after its first.
    func extractContinuation(containers: ContainerPath, range: Range<Int>) -> ExtractedContent {
        collect(linesIn(range), containers: containers, firstLineIsLeafStart: false) { _, _ in }
    }

    /// A cursor past the prefixes `containers` put on `line`. On a leaf's first line, an item's columns may hold its
    /// marker; otherwise they must be indentation, and a line without them is a lazy continuation that keeps the rest
    /// of its text. A leaf's first line can be lazy too: the text after the reference definitions it continued
    /// (`BlockWalker.splitLeadingDefinitions`), or a table's header row, a paragraph's last line before it took it.
    func stripContainers(_ line: Range<Int>, containers: ContainerPath, isFirstLine: Bool) -> LineCursor {
        var cursor = LineCursor(bytes: source.bytes, line: withoutLineEnding(line))
        for frame in containers.frames {
            switch frame {
            case .quote:
                guard cursor.indent <= 3, cursor.byte(atIndentOffset: true) == UInt8(ascii: ">") else {
                    cursor.isLazy = !cursor.isBlankRest
                    cursor.matchesContainers = false
                    return cursor
                }
                cursor.skipWhitespace()
                cursor.advance(columns: 1)
                if cursor.current == 32 || cursor.current == 9 {
                    cursor.advance(columns: 1)
                }
            case .listItem(let item):
                // The item's opening line holds its marker in the columns its content is indented by. A lazy line
                // has fewer columns of indentation too, but no marker.
                let opensItem = isFirstLine && cursor.indent < item.contentIndent && cursor.startsWithListMarker
                if opensItem || cursor.indent >= item.contentIndent {
                    cursor.advance(columns: item.contentIndent)
                    if opensItem, item.task != nil {
                        // The task box, which cmark's tasklist extension consumes as 3 bytes the same way, and the
                        // space after it, which `ContainerPrefixes` writes back with the box.
                        cursor.advance(columns: 3)
                        if cursor.current == 32 || cursor.current == 9 {
                            cursor.advance(columns: 1)
                        }
                    }
                } else if cursor.isBlankRest {
                    cursor.skipWhitespace()
                } else {
                    cursor.isLazy = true
                    cursor.matchesContainers = false
                    return cursor
                }
            }
        }
        return cursor
    }

    // MARK: Kinds

    private func atxHeading(_ line: Range<Int>?, containers: ContainerPath) -> ExtractedContent {
        guard let line else {
            return ExtractedContent(text: [], lineOrigins: [])
        }
        var cursor = stripContainers(line, containers: containers, isFirstLine: true)
        cursor.skipWhitespace()
        while cursor.current == UInt8(ascii: "#") {
            cursor.advance(columns: 1)
        }
        cursor.skipWhitespace()
        let start = cursor.rest.range.lowerBound
        var end = trimTrailingWhitespace(cursor.rest.range).upperBound
        // A closing run of `#`s counts only when whitespace precedes it (or it's all there is).
        var hashes = end
        while hashes > start, source.bytes[hashes - 1] == UInt8(ascii: "#") {
            hashes -= 1
        }
        if hashes < end, hashes == start || isSpace(source.bytes[hashes - 1]) {
            end = trimTrailingWhitespace(start..<hashes).upperBound
        }
        return ExtractedContent(text: Array(source.bytes[start..<end]), lineOrigins: [start])
    }

    private func fencedCode(_ lines: [Range<Int>], containers: ContainerPath, fence: (character: UInt8, length: Int)) -> ExtractedContent {
        guard let opening = lines.first else {
            return ExtractedContent(text: [], lineOrigins: [])
        }
        // Body lines lose up to as many columns of indentation as the opening fence had.
        let fenceIndent = stripContainers(opening, containers: containers, isFirstLine: true).indent
        var body = Array(lines.dropFirst())
        if let last = body.last, isClosingFence(stripContainers(last, containers: containers, isFirstLine: false), fence: fence) {
            body.removeLast()
        }
        return collect(body, containers: containers, firstLineIsLeafStart: false) { cursor, _ in
            cursor.advance(columns: min(fenceIndent, cursor.indent))
        }
    }

    /// Whether the fenced code block at `range`, written under `containers`' prefixes, ends with its closing fence. One
    /// left open runs on to its innermost container's end, taking in what follows there.
    func closesFence(_ range: Range<Int>, containers: ContainerPath, fence: (character: UInt8, length: Int)) -> Bool {
        // Only the last line is read: a code block can be millions of lines long.
        guard !range.isEmpty, case let last = source.line(containing: range.upperBound - 1), last > source.line(containing: range.lowerBound) else {
            return false
        }
        return isClosingFence(stripContainers(source.lineRange(last), containers: containers, isFirstLine: false), fence: fence)
    }

    // MARK: Helpers

    /// Strips each line's container prefixes, lets `body` advance past the leaf's own syntax, and joins what remains.
    private func collect<Lines: Sequence<Range<Int>>>(
        _ lines: Lines,
        containers: ContainerPath,
        firstLineIsLeafStart: Bool = true,
        _ body: (inout LineCursor, Int) -> Void
    ) -> ExtractedContent {
        var text: [UInt8] = []
        var origins: [Int] = []
        var paddings: [Int] = []
        for (index, line) in lines.enumerated() {
            var cursor = stripContainers(line, containers: containers, isFirstLine: firstLineIsLeafStart && index == 0)
            body(&cursor, index)
            if index > 0 {
                text.append(10)
            }
            let rest = cursor.rest
            text += repeatElement(UInt8(ascii: " "), count: rest.padding)
            text += source.bytes[rest.range]
            origins.append(rest.range.lowerBound)
            paddings.append(rest.padding)
        }
        return ExtractedContent(text: text, lineOrigins: origins, linePaddings: paddings)
    }

    private func linesIn(_ range: Range<Int>) -> [Range<Int>] {
        guard !range.isEmpty else {
            return []
        }
        let first = source.line(containing: range.lowerBound)
        let last = source.line(containing: range.upperBound - 1)
        return (first...last).map { source.lineRange($0) }
    }

    /// `line` without its line ending, nor the byte order mark a source can start with (pasted text, or a file whose
    /// own mark came twice), which cmark skips before reading anything.
    private func withoutLineEnding(_ line: Range<Int>) -> Range<Int> {
        var end = line.upperBound
        while end > line.lowerBound, source.bytes[end - 1] == 10 || source.bytes[end - 1] == 13 {
            end -= 1
        }
        let start = line.lowerBound == 0 && source.bytes.starts(with: Self.byteOrderMark) ? min(3, end) : line.lowerBound
        return start..<end
    }

    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    private func trimTrailingWhitespace(_ range: Range<Int>) -> Range<Int> {
        var end = range.upperBound
        while end > range.lowerBound, isSpace(source.bytes[end - 1]) {
            end -= 1
        }
        return range.lowerBound..<end
    }

    private func isClosingFence(_ cursor: LineCursor, fence: (character: UInt8, length: Int)) -> Bool {
        guard cursor.indent <= 3 else {
            return false
        }
        var cursor = cursor
        cursor.skipWhitespace()
        let content = source.bytes[cursor.rest.range]
        let run = content.prefix { $0 == fence.character }.count
        return run >= fence.length && content.dropFirst(run).allSatisfy { isSpace($0) }
    }

    private func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9
    }
}

/// A position in one source line that counts visual columns the way cmark does (tabs stop every 4 columns), so a
/// prefix can consume part of a tab and leave the rest as content.
struct LineCursor {
    private let bytes: [UInt8]
    private let end: Int
    private(set) var position: Int
    private(set) var column = 0
    /// Whether the tab at `position` is partly consumed, with `column` inside it.
    private var isInsideTab = false
    /// Whether `ContentExtractor.stripContainers` stopped at a container whose prefix the line lacks: a lazy
    /// continuation line, which continues a paragraph without its containers' markers.
    var isLazy = false
    /// Whether `ContentExtractor.stripContainers` found every container's prefix on the line: not on a lazy one, nor on a
    /// blank one without a quote's `>`, which ends the quote.
    var matchesContainers = true

    init(bytes: [UInt8], line: Range<Int>) {
        self.bytes = bytes
        self.position = line.lowerBound
        self.end = line.upperBound
    }

    var current: UInt8? { position < end ? bytes[position] : nil }

    /// Columns of spaces and tabs from here to the first other byte.
    var indent: Int {
        var column = column
        var position = position
        while position < end {
            switch bytes[position] {
            case 32:
                column += 1
            case 9:
                column += 4 - column % 4
            default:
                return column - self.column
            }
            position += 1
        }
        return column - self.column
    }

    var isBlankRest: Bool { bytes[position..<end].allSatisfy { $0 == 32 || $0 == 9 } }

    /// Whether a list marker (`LineClassifier.listMarkerEnd`) follows at most 3 columns of indentation: what opens an
    /// item, and what no lazy continuation line starts with, since cmark reads one as a new item.
    var startsWithListMarker: Bool {
        guard indent < 4 else {
            return false
        }
        var position = position
        while position < end, bytes[position] == 32 || bytes[position] == 9 {
            position += 1
        }
        return LineClassifier.listMarkerEnd(bytes[position..<end]) != nil
    }

    /// The first byte after any indentation, when `atIndentOffset`; otherwise the current byte.
    func byte(atIndentOffset: Bool) -> UInt8? {
        var position = position
        while atIndentOffset, position < end, bytes[position] == 32 || bytes[position] == 9 {
            position += 1
        }
        return position < end ? bytes[position] : nil
    }

    /// What remains: the spaces left of a partly consumed tab, then the bytes after it.
    var rest: (padding: Int, range: Range<Int>) {
        isInsideTab ? (4 - column % 4, (position + 1)..<end) : (0, position..<end)
    }

    /// Advances `columns` columns over any bytes, stopping inside a tab when it's wider than what's left.
    mutating func advance(columns: Int) {
        var remaining = columns
        while remaining > 0, position < end {
            if bytes[position] == 9 {
                let width = 4 - column % 4
                if width > remaining {
                    column += remaining
                    isInsideTab = true
                    return
                }
                column += width
                remaining -= width
            } else {
                column += 1
                remaining -= 1
            }
            position += 1
            isInsideTab = false
        }
    }

    mutating func skipWhitespace() {
        advance(columns: indent)
    }
}
