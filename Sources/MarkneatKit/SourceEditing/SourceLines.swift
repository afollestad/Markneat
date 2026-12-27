import Foundation

/// One line of source mode's text, as its commands read it: lines split as `NSString` splits them, as the highlighter
/// does, so the states it knows (`SourceLineStates`) line up.
struct SourceLine {
    enum Kind: Equatable {
        /// Text Markdown reads as blocks: paragraphs, headings, items, quotes, breaks, and table rows.
        case prose
        /// A fence's line, or one inside it.
        case code
        /// Front matter's line, fences included.
        case frontMatter
    }

    /// The whole line, its ending included.
    let range: Range<Int>
    /// Its text without the ending.
    let units: [UInt16]
    let ending: String
    /// The state it starts in, and the one the next line starts in.
    let state: MarkdownLineLexer.State
    let next: MarkdownLineLexer.State
    let kind: Kind
    let prefixes: SourceLinePrefixes

    var start: Int {
        range.lowerBound
    }

    /// Where its text ends, before the ending.
    var contentEnd: Int {
        range.lowerBound + units.count
    }

    /// Whether it holds nothing but its containers' markers and spaces.
    var isBlank: Bool {
        prefixes.contentStart == units.count
    }

    /// Text Markdown reads inline styles in: prose that isn't a break or a table's delimiter row.
    var takesInlines: Bool {
        guard kind == .prose else {
            return false
        }
        return !prefixes.isThematicBreak && !prefixes.isDelimiterRow(in: units)
    }

    func text(_ range: Range<Int>) -> String {
        String(utf16CodeUnits: Array(units[range]), count: range.count)
    }
}

/// Source mode's text, read a line at a time.
struct SourceLines {
    let text: NSString
    let states: SourceLineStates

    var length: Int {
        text.length
    }

    /// The start of the line holding `location`.
    func lineStart(at location: Int) -> Int {
        text.lineRange(for: NSRange(location: min(max(location, 0), length), length: 0)).location
    }

    /// The line starting at `start`, read in `state` when the caller knows it from the line above.
    func line(startingAt start: Int, in state: MarkdownLineLexer.State? = nil) -> SourceLine {
        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        text.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: min(start, length), length: 0))
        var units = [UInt16](repeating: 0, count: contentsEnd - lineStart)
        units.withUnsafeMutableBufferPointer { buffer in
            if let base = buffer.baseAddress {
                text.getCharacters(base, range: NSRange(location: lineStart, length: contentsEnd - lineStart))
            }
        }
        let ending = text.substring(with: NSRange(location: contentsEnd, length: lineEnd - contentsEnd))
        let state = state ?? states(lineStart)
        let next = MarkdownLineLexer.state(after: units, startingIn: state, isFirstLine: lineStart == 0)
        let kind: SourceLine.Kind = switch (state, next) {
        case (.normal, .frontMatterStart):
            opensFrontMatter(at: lineEnd) ? .frontMatter : .prose
        case (.frontMatterStart, .normal) where units.allSatisfy(MarkdownLineLexer.isSpace):
            .prose
        case (.frontMatterStart, _), (.frontMatter, _), (.normal, .frontMatter):
            .frontMatter
        case (.fencedCode, _), (.normal, .fencedCode):
            .code
        case (.normal, .normal):
            .prose
        }
        var codeQuoteDepth: Int?
        if case .fencedCode(let open) = state {
            codeQuoteDepth = open.quoteDepth
        }
        let prefixes = SourceLinePrefixes(units, codeQuoteDepth: codeQuoteDepth)
        return SourceLine(range: lineStart..<lineEnd, units: units, ending: ending, state: state, next: next, kind: kind, prefixes: prefixes)
    }

    /// Whether the line at `second`, after an opening `---`, makes that front matter's.
    private func opensFrontMatter(at second: Int) -> Bool {
        second < length && line(startingAt: second, in: .frontMatterStart).kind == .frontMatter
    }

    /// The line holding `location`.
    func line(at location: Int) -> SourceLine {
        line(startingAt: lineStart(at: location))
    }

    func next(after line: SourceLine) -> SourceLine? {
        line.range.upperBound < length || (line.range.upperBound == length && !line.ending.isEmpty)
            ? self.line(startingAt: line.range.upperBound, in: line.next) : nil
    }

    func previous(before line: SourceLine) -> SourceLine? {
        line.start > 0 ? self.line(startingAt: lineStart(at: line.start - 1)) : nil
    }

    /// Calls `body` with each line `selection` touches, but the line a selection only reaches the start of.
    func forEachLine(covering selection: Range<Int>, _ body: (SourceLine) -> Void) {
        var line = line(at: selection.lowerBound)
        while true {
            body(line)
            guard line.range.upperBound < selection.upperBound, let next = next(after: line) else {
                return
            }
            line = next
        }
    }

    /// The selection's last line, for commands that act at its end: the line before when a selection only reaches the
    /// start of one.
    func lastLine(of selection: Range<Int>) -> SourceLine {
        let end = !selection.isEmpty && selection.upperBound > 0 && lineStart(at: selection.upperBound) == selection.upperBound
            ? selection.upperBound - 1 : selection.upperBound
        return line(at: max(end, selection.lowerBound))
    }
}
