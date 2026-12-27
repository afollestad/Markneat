import Foundation

/// A span of a Markdown source line worth coloring, in UTF-16 offsets into the line, as text views measure.
public struct MarkdownLineToken: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case headingMarker
        case heading
        /// `*`, `_`, and `~` runs that open or close emphasis, strong, or strikethrough.
        case emphasisMarker
        case code
        /// A fence line, ```` ``` ```` or `~~~` with its info string.
        case fence
        /// A line inside a fenced code block.
        case codeBlock
        case quoteMarker
        case listMarker
        case taskBox
        /// A link's or image's text, brackets included.
        case link
        /// A link's destination, parentheses included, or an autolink.
        case url
        case html
        case thematicBreak
        case frontMatter
        /// A backslash and the punctuation it escapes.
        case escape
    }

    public let range: Range<Int>
    public let kind: Kind

    public init(_ range: Range<Int>, _ kind: Kind) {
        self.range = range
        self.kind = kind
    }
}

/// Tokenizes Markdown one line at a time, for source mode's coloring of just the lines on screen.
///
/// It colors, it doesn't parse: lines are read on their own, with only the state a fenced code block or front matter
/// carries from one line to the next, so the result can differ from cmark's reading at the edges (a lazy continuation, a
/// list that ends around a fence). `MarkdownParser` stays the authority on structure.
public enum MarkdownLineLexer {
    /// What a line starts inside.
    public enum State: Hashable, Sendable {
        case normal
        case fencedCode(OpenFence)
        /// After a document's opening `---`, which opens front matter unless the next line is blank (`FrontMatterScanner`).
        case frontMatterStart
        case frontMatter
    }

    /// A fenced code block still open, and the containers its opening line sat in, which every line inside repeats.
    public struct OpenFence: Hashable, Sendable {
        /// A backtick or a tilde.
        public let character: UInt16
        public let length: Int
        /// How many `>` markers came before the opener: a line with fewer has left the quote, and the block with it.
        public let quoteDepth: Int
        /// The list indentation after those markers, which lines inside the block repeat before their own text.
        public let indent: Int
        /// The language the opener's info string names (`CodeTokenizer.language(named:)`), which the lines inside are
        /// colored as. Part of the state, so an edit to the info string recolors the block.
        public let language: CodeLanguage?

        public init(character: UInt16, length: Int, quoteDepth: Int = 0, indent: Int = 0, language: CodeLanguage? = nil) {
            self.character = character
            self.length = length
            self.quoteDepth = quoteDepth
            self.indent = indent
            self.language = language
        }
    }

    /// The tokens of `line` (without its line ending), read starting in `state`, and the state the next line starts in.
    /// `isFirstLine` lets a document's opening `---` start front matter.
    public static func lex(_ line: String, startingIn state: State, isFirstLine: Bool = false) -> (tokens: [MarkdownLineToken], next: State) {
        let units = Array(line.utf16)
        switch state {
        case .fencedCode(let open):
            return lexInside(open, units: units, line: line)
        case .frontMatterStart where units.allSatisfy(isSpace):
            return ([], .normal)
        case .frontMatterStart, .frontMatter:
            let next: State = isFrontMatterFence(units) || isFrontMatterFence(units, of: "...") ? .normal : .frontMatter
            return (units.isEmpty ? [] : [MarkdownLineToken(0..<units.count, .frontMatter)], next)
        case .normal:
            if isFirstLine, isFrontMatterFence(units) {
                return ([MarkdownLineToken(0..<units.count, .frontMatter)], .frontMatterStart)
            }
            var lexer = Lexer(units: units)
            let next = lexer.lexLine()
            return (lexer.tokens, next)
        }
    }

    /// The state the line after `line` starts in, without tokenizing `line`'s inlines: what a highlighter needs for
    /// the lines it skips on the way to the ones on screen.
    public static func state(after line: String, startingIn state: State, isFirstLine: Bool = false) -> State {
        Self.state(after: Array(line.utf16), startingIn: state, isFirstLine: isFirstLine)
    }

    /// `state(after:startingIn:isFirstLine:)` for a line's UTF-16 units, which a highlighter can read straight from its
    /// text.
    public static func state(after units: [UInt16], startingIn state: State, isFirstLine: Bool = false) -> State {
        switch state {
        case .fencedCode, .frontMatterStart, .frontMatter:
            return lex(String(utf16CodeUnits: units, count: units.count), startingIn: state, isFirstLine: isFirstLine).next
        case .normal:
            if isFirstLine, isFrontMatterFence(units) {
                return .frontMatterStart
            }
            var lexer = Lexer(units: units)
            return lexer.openedFence().map { .fencedCode($0) } ?? .normal
        }
    }

    /// What a line must hold to change `state` for the line after it, when only some lines can: a run of at least
    /// `length` of one of `characters`, since only a fence opens or closes one, and only inside a quote can a line without
    /// one end a fence, by leaving the quote. Any other line starts the next in the same state, so a highlighter can
    /// skip straight past it; a document's first line is read anyway, since it can open front matter.
    public static func fenceRun(changing state: State) -> (characters: [UInt16], length: Int)? {
        switch state {
        case .normal:
            ([backtick, tilde], 3)
        case .fencedCode(let open):
            open.quoteDepth == 0 ? ([open.character], open.length) : nil
        case .frontMatterStart, .frontMatter:
            nil
        }
    }

    /// A line inside an open fence: past the opener's quote markers and list indent, either the closer or code. A line
    /// short of the quote markers has left the quote, which ends the block, so it reads as an ordinary line.
    private static func lexInside(_ open: OpenFence, units: [UInt16], line: String) -> (tokens: [MarkdownLineToken], next: State) {
        var tokens: [MarkdownLineToken] = []
        var index = 0
        for _ in 0..<open.quoteDepth {
            let marker = indentEnd(units, from: index)
            guard marker < units.count, units[marker] == 0x3E else {
                return lex(line, startingIn: .normal)
            }
            let end = marker + 1 < units.count && isSpace(units[marker + 1]) ? marker + 2 : marker + 1
            tokens.append(MarkdownLineToken(marker..<end, .quoteMarker))
            index = end
        }
        var content = index
        while content < units.count, content - index < open.indent, units[content] == 0x20 {
            content += 1
        }
        if let fence = fence(in: units, from: indentEnd(units, from: content)), fence.character == open.character,
           fence.length >= open.length, units[fence.end...].allSatisfy(isSpace) {
            tokens.append(MarkdownLineToken(fence.start..<units.count, .fence))
            return (tokens, .normal)
        }
        if index < units.count {
            tokens.append(MarkdownLineToken(index..<units.count, .codeBlock))
        }
        return (tokens, .fencedCode(open))
    }

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09
    }

    /// Past up to three spaces of indentation.
    static func indentEnd(_ units: [UInt16], from start: Int) -> Int {
        var index = start
        while index < units.count, index - start < 3, units[index] == 0x20 {
            index += 1
        }
        return index
    }

    /// A code fence's opening or closing run.
    struct Fence {
        let character: UInt16
        let length: Int
        /// Where the run starts and ends in the line.
        let start: Int
        let end: Int
    }

    /// A fence of three or more backticks or tildes at `start`.
    static func fence(in units: [UInt16], from start: Int) -> Fence? {
        guard start < units.count, units[start] == backtick || units[start] == tilde else {
            return nil
        }
        let character = units[start]
        var end = start
        while end < units.count, units[end] == character {
            end += 1
        }
        guard end - start >= 3 else {
            return nil
        }
        // A backtick fence's info string can't hold a backtick, or it's inline code.
        if character == backtick, units[end...].contains(backtick) {
            return nil
        }
        return Fence(character: character, length: end - start, start: start, end: end)
    }

    /// Spaces after it don't count, as `FrontMatterScanner` reads it.
    static func isFrontMatterFence(_ units: [UInt16], of fence: String = "---") -> Bool {
        units.starts(with: fence.utf16) && units[3...].allSatisfy(isSpace)
    }

    static let backtick: UInt16 = 0x60
    static let tilde: UInt16 = 0x7E
}

/// One normal line's scan, from container prefixes to inline spans.
struct Lexer {
    let units: [UInt16]
    var tokens: [MarkdownLineToken] = []

    init(units: [UInt16]) {
        self.units = units
    }

    /// The fence the line opens, past its container prefixes, with those containers; `lex` and `state(after:)` share it
    /// so they agree.
    mutating func openedFence() -> MarkdownLineLexer.OpenFence? {
        let contentStart = containerPrefixes()
        guard let fence = MarkdownLineLexer.fence(in: units, from: MarkdownLineLexer.indentEnd(units, from: contentStart)) else {
            return nil
        }
        let quotes = tokens.filter { $0.kind == .quoteMarker }
        let quoteEnd = quotes.last?.range.upperBound ?? 0
        let info = String(utf16CodeUnits: Array(units[fence.end...]), count: units.count - fence.end)
        return MarkdownLineLexer.OpenFence(
            character: fence.character,
            length: fence.length,
            quoteDepth: quotes.count,
            indent: max(0, contentStart - quoteEnd),
            language: CodeTokenizer.language(named: info)
        )
    }

    mutating func lexLine() -> MarkdownLineLexer.State {
        if let fence = openedFence() {
            let start = MarkdownLineLexer.indentEnd(units, from: tokens.last.map(\.range.upperBound) ?? 0)
            tokens.append(MarkdownLineToken(start..<units.count, .fence))
            return .fencedCode(fence)
        }
        let content = MarkdownLineLexer.indentEnd(units, from: tokens.last.map(\.range.upperBound) ?? 0)
        if isThematicBreak(from: content) {
            tokens.append(MarkdownLineToken(content..<units.count, .thematicBreak))
            return .normal
        }
        if let end = headingMarkerEnd(from: content) {
            tokens.append(MarkdownLineToken(content..<end, .headingMarker))
            if end < units.count {
                tokens.append(MarkdownLineToken(end..<units.count, .heading))
            }
        }
        inlines(from: content)
        return .normal
    }

    /// Quote markers, list markers, and a task box, in any nesting; returns where the line's own content starts.
    private mutating func containerPrefixes() -> Int {
        var index = 0
        while true {
            let marker = MarkdownLineLexer.indentEnd(units, from: index)
            guard marker < units.count else {
                return index
            }
            if units[marker] == 0x3E {
                let end = marker + 1 < units.count && MarkdownLineLexer.isSpace(units[marker + 1]) ? marker + 2 : marker + 1
                tokens.append(MarkdownLineToken(marker..<end, .quoteMarker))
                index = end
            } else if let end = listMarkerEnd(from: marker) {
                tokens.append(MarkdownLineToken(marker..<end, .listMarker))
                index = end
                if let box = taskBoxEnd(from: index) {
                    tokens.append(MarkdownLineToken(index..<box, .taskBox))
                    return box
                }
            } else {
                return index
            }
        }
    }

    /// `-`, `*`, or `+`, or one to nine digits and `.` or `)`, then a space or the line's end.
    func listMarkerEnd(from start: Int) -> Int? {
        var end = start
        let unit = units[start]
        if unit == 0x2D || unit == 0x2A || unit == 0x2B {
            end += 1
            // `***` and `---` are breaks, not markers followed by more.
            if isThematicBreak(from: start) {
                return nil
            }
        } else {
            while end < units.count, end - start < 9, (0x30...0x39).contains(units[end]) {
                end += 1
            }
            guard end > start, end < units.count, units[end] == 0x2E || units[end] == 0x29 else {
                return nil
            }
            end += 1
        }
        guard end == units.count || MarkdownLineLexer.isSpace(units[end]) else {
            return nil
        }
        return end < units.count ? end + 1 : end
    }

    func taskBoxEnd(from start: Int) -> Int? {
        guard start + 2 < units.count, units[start] == 0x5B, units[start + 2] == 0x5D,
              units[start + 1] == 0x20 || units[start + 1] == 0x78 || units[start + 1] == 0x58 else {
            return nil
        }
        return start + 3
    }

    func isThematicBreak(from start: Int) -> Bool {
        guard start < units.count, [0x2D, 0x2A, 0x5F].contains(units[start]) else {
            return false
        }
        let marker = units[start]
        var count = 0
        for unit in units[start...] {
            if unit == marker {
                count += 1
            } else if !MarkdownLineLexer.isSpace(unit) {
                return false
            }
        }
        return count >= 3
    }

    func headingMarkerEnd(from start: Int) -> Int? {
        var end = start
        while end < units.count, units[end] == 0x23 {
            end += 1
        }
        guard (1...6).contains(end - start), end == units.count || MarkdownLineLexer.isSpace(units[end]) else {
            return nil
        }
        return end
    }

    // MARK: - Inlines

    private mutating func inlines(from start: Int) {
        var index = start
        while index < units.count {
            index = inline(at: index)
        }
    }

    /// Lexes whatever starts at `index` and returns where scanning goes on.
    private mutating func inline(at index: Int) -> Int {
        switch units[index] {
        case 0x5C where index + 1 < units.count && isASCIIPunctuation(units[index + 1]):
            tokens.append(MarkdownLineToken(index..<(index + 2), .escape))
            return index + 2
        case MarkdownLineLexer.backtick:
            return codeSpan(at: index)
        case 0x2A, 0x5F, 0x7E:
            return delimiterRun(at: index)
        case 0x5B:
            return link(at: index, textStart: index) ?? index + 1
        case 0x21 where index + 1 < units.count && units[index + 1] == 0x5B:
            return link(at: index, textStart: index + 1) ?? index + 1
        case 0x3C:
            return angle(at: index)
        default:
            return index + 1
        }
    }

    private mutating func codeSpan(at start: Int) -> Int {
        var end = start
        while end < units.count, units[end] == MarkdownLineLexer.backtick {
            end += 1
        }
        let length = end - start
        var scan = end
        while scan < units.count {
            if units[scan] == MarkdownLineLexer.backtick {
                var close = scan
                while close < units.count, units[close] == MarkdownLineLexer.backtick {
                    close += 1
                }
                if close - scan == length {
                    tokens.append(MarkdownLineToken(start..<close, .code))
                    return close
                }
                scan = close
            } else {
                scan += 1
            }
        }
        // Unclosed on this line: literal backticks.
        return end
    }

    /// A run of `*`, `_`, or `~` touching text on at least one side: a delimiter, as far as coloring goes.
    private mutating func delimiterRun(at start: Int) -> Int {
        let unit = units[start]
        var end = start
        while end < units.count, units[end] == unit {
            end += 1
        }
        let before = start > 0 ? units[start - 1] : 0x20
        let after = end < units.count ? units[end] : 0x20
        let touchesText = !MarkdownLineLexer.isSpace(after) || !MarkdownLineLexer.isSpace(before)
        // A single `~` is plain text, and `_` inside a word (snake_case) isn't emphasis.
        let isIntraword = unit == 0x5F && isWordCharacter(before) && isWordCharacter(after)
        if touchesText, !isIntraword, unit != 0x7E || end - start >= 2 {
            tokens.append(MarkdownLineToken(start..<end, .emphasisMarker))
        }
        return end
    }

    /// `[text](destination)` or `![alt](source)`, or a bracketed reference; returns the end, or `nil` when it isn't one.
    private mutating func link(at start: Int, textStart: Int) -> Int? {
        var depth = 0
        var close = textStart
        while close < units.count {
            if units[close] == 0x5C {
                close += 2
                continue
            }
            if units[close] == 0x5B {
                depth += 1
            } else if units[close] == 0x5D {
                depth -= 1
                if depth == 0 {
                    break
                }
            }
            close += 1
        }
        guard close < units.count else {
            return nil
        }
        tokens.append(MarkdownLineToken(start..<(close + 1), .link))
        let destination = close + 1
        guard destination < units.count, units[destination] == 0x28, let end = units[destination...].firstIndex(of: 0x29) else {
            return close + 1
        }
        tokens.append(MarkdownLineToken(destination..<(end + 1), .url))
        return end + 1
    }

    /// An autolink (`<https://…>`) or an HTML tag.
    private mutating func angle(at start: Int) -> Int {
        guard let end = units[start...].firstIndex(of: 0x3E), end > start + 1 else {
            return start + 1
        }
        let inner = String(utf16CodeUnits: Array(units[(start + 1)..<end]), count: end - start - 1)
        if inner.contains("://") || (inner.contains("@") && !inner.contains(" ")) {
            tokens.append(MarkdownLineToken(start..<(end + 1), .url))
        } else if let first = inner.unicodeScalars.first, first.properties.isAlphabetic || first == "/" || first == "!" {
            tokens.append(MarkdownLineToken(start..<(end + 1), .html))
        } else {
            return start + 1
        }
        return end + 1
    }

    private func isASCIIPunctuation(_ unit: UInt16) -> Bool {
        (0x21...0x2F).contains(unit) || (0x3A...0x40).contains(unit) || (0x5B...0x60).contains(unit) || (0x7B...0x7E).contains(unit)
    }

    private func isWordCharacter(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else {
            return true
        }
        return scalar.properties.isAlphabetic || (0x30...0x39).contains(unit)
    }
}
