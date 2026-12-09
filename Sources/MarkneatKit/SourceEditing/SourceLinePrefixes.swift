import Foundation

/// A source line's container markers, heading marker, and where its own text starts, read through the highlighter's
/// `Lexer` so commands and coloring agree on what a marker is. Unlike the lexer, it takes a list marker at any
/// indentation: a line read alone can't tell a nested item from indented code, and commands act on items.
struct SourceLinePrefixes {
    struct Marker {
        /// The marker and the one space after it (`- `, `12. `).
        let range: Range<Int>
        /// A task box after it, `[ ]` or `[x]`.
        let box: Range<Int>?
        /// Where the quote markers before it end: its column counts from there.
        let base: Int
        /// Where its item's text starts: past up to four spaces after the marker, or one when more make it code.
        let textStart: Int
        /// An ordered marker's number.
        let number: Int?

        var column: Int {
            range.lowerBound - base
        }

        /// The column its item's text starts at, as continuation lines indent to.
        var contentColumn: Int {
            textStart - base
        }
    }

    /// Each `>` and the space after it, outermost first.
    private(set) var quotes: [Range<Int>] = []
    /// List markers, outermost first.
    private(set) var markers: [Marker] = []
    /// Where the line's own text starts, past its containers' markers and the spaces after them.
    private(set) var contentStart = 0
    /// A heading's `#`s and the spaces after them.
    private(set) var heading: Range<Int>?
    /// A closed heading's trailing `#`s and the spaces around them.
    private(set) var headingClose: Range<Int>?
    private(set) var isThematicBreak = false

    /// A line in a fence takes only the quotes the fence opened in (`codeQuoteDepth`): the rest is code, whatever it reads as.
    init(_ units: [UInt16], codeQuoteDepth: Int? = nil) {
        let lexer = Lexer(units: units)
        var index = 0
        while true {
            let start = Self.spacesEnd(units, from: index)
            guard start < units.count else {
                contentStart = units.count
                return
            }
            if let codeQuoteDepth {
                guard quotes.count < codeQuoteDepth, units[start] == 0x3E else {
                    contentStart = start
                    return
                }
            }
            if units[start] == 0x3E {
                let end = start + 1 < units.count && MarkdownLineLexer.isSpace(units[start + 1]) ? start + 2 : start + 1
                quotes.append(start..<end)
                index = end
                continue
            }
            guard let end = lexer.listMarkerEnd(from: start) else {
                break
            }
            let box = lexer.taskBoxEnd(from: end).map { end..<$0 }
            let digits = units[start..<end].prefix { $0 >= 0x30 && $0 <= 0x39 }
            let number = digits.isEmpty ? nil : Int(String(decoding: digits, as: UTF16.self))
            let spaced = Self.spacesEnd(units, from: end)
            var textStart = spaced < units.count && spaced - end <= 3 ? spaced : end
            // A marker ending the line (an empty item) has its text a space past it.
            if end == units.count, !MarkdownLineLexer.isSpace(units[end - 1]) {
                textStart += 1
            }
            markers.append(Marker(range: start..<end, box: box, base: quotes.last?.upperBound ?? 0, textStart: textStart, number: number))
            index = box?.upperBound ?? end
            if box != nil {
                break
            }
        }
        contentStart = Self.spacesEnd(units, from: index)
        isThematicBreak = lexer.isThematicBreak(from: contentStart)
        if !isThematicBreak, let end = lexer.headingMarkerEnd(from: contentStart) {
            readHeading(units, markerEnd: end)
        }
    }

    private mutating func readHeading(_ units: [UInt16], markerEnd end: Int) {
        let textStart = Self.spacesEnd(units, from: end)
        heading = contentStart..<textStart
        // A closing sequence: `#`s after a space, then only spaces.
        var close = units.count
        while close > textStart, MarkdownLineLexer.isSpace(units[close - 1]) {
            close -= 1
        }
        var hashes = close
        while hashes > textStart, units[hashes - 1] == 0x23 {
            hashes -= 1
        }
        if hashes < close, hashes == textStart || MarkdownLineLexer.isSpace(units[hashes - 1]) {
            var spaces = hashes
            while spaces > textStart, MarkdownLineLexer.isSpace(units[spaces - 1]) {
                spaces -= 1
            }
            headingClose = spaces..<units.count
        }
    }

    /// Where the text the line's inline styles go on starts and ends: past a heading's markers.
    func inlineRange(in units: [UInt16]) -> Range<Int> {
        let start = heading?.upperBound ?? contentStart
        return start..<max(start, headingClose?.lowerBound ?? units.count)
    }

    /// Where the quote markers end: what a line inside the same quotes repeats.
    var quoteEnd: Int {
        quotes.last?.upperBound ?? 0
    }

    var innermost: Marker? {
        markers.last
    }

    /// Whether the text is a table's delimiter row (`| --- | :-: |`).
    func isDelimiterRow(in units: [UInt16]) -> Bool {
        let text = units[contentStart...]
        return text.contains(0x7C) && text.contains(0x2D)
            && text.allSatisfy { $0 == 0x7C || $0 == 0x2D || $0 == 0x3A || MarkdownLineLexer.isSpace($0) }
    }

    /// The prefix a new line in the same containers starts with: the quote markers as written, and the list markers as
    /// spaces to their text's column, the way an item's later lines indent. An item's later line, which has no marker, can't tell
    /// its item from here (`SourceCommands.continuation(of:in:)`).
    func continuation(in units: [UInt16]) -> String {
        // A task's box is its text's, not a container's: later lines indent to the marker's text column.
        let containers = (quotes.map { ($0, true) } + markers.map { ($0.range.lowerBound..<$0.textStart, false) })
            .sorted { $0.0.lowerBound < $1.0.lowerBound }
        var result = ""
        var index = 0
        for (range, isQuote) in containers {
            if isQuote {
                result += String(repeating: " ", count: range.lowerBound - index) + String(utf16CodeUnits: Array(units[range]), count: range.count)
            } else {
                result += String(repeating: " ", count: range.upperBound - index)
            }
            index = range.upperBound
        }
        return result
    }

    /// The quote markers as written, and any list markers before them as spaces: a line in the same quotes.
    func quotePrefix(in units: [UInt16]) -> String {
        let units = Array(continuation(in: units).utf16.prefix(quoteEnd))
        return String(utf16CodeUnits: units, count: units.count)
    }

    static func spacesEnd(_ units: [UInt16], from start: Int) -> Int {
        var index = start
        while index < units.count, MarkdownLineLexer.isSpace(units[index]) {
            index += 1
        }
        return index
    }
}
