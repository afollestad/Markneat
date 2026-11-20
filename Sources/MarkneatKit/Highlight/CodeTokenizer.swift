import Foundation

/// What a span of code is, for the editor to color; each language maps its constructs onto these few kinds.
public enum CodeTokenKind: Sendable, Hashable {
    /// Keywords and literals (`true`, `nil`, `null`), Bash variables, Ruby symbols, CSS at-rules and functions, and SQL
    /// functions.
    case keyword
    case string
    case comment
    /// Numbers with their suffixes (`10px`, `1.5f`), CSS hex colors, and TOML dates.
    case number
    /// `@name` annotations, Rust `#[…]` attributes, and C preprocessor directives.
    case attribute
    /// Markup tag names, declarations, and entities, and TOML table headers.
    case tag
    /// JSON, YAML, and TOML keys, CSS properties, and markup attribute names.
    case key
}

/// A span of a code block to color.
public struct CodeToken: Sendable, Hashable {
    /// UTF-16 range in the tokenized text (the editor applies it to an `NSAttributedString`).
    public let range: NSRange
    public let kind: CodeTokenKind

    public init(range: NSRange, kind: CodeTokenKind) {
        self.range = range
        self.kind = kind
    }
}

/// A language `CodeTokenizer` reads, resolved from a fence's info string by `CodeTokenizer.language(named:)`.
public struct CodeLanguage: Sendable, Hashable {
    let name: Name
}

/// Colors fenced code blocks: comments, strings, numbers, keywords, and a few constructs particular to each language.
///
/// It colors, it doesn't parse. One pass over the UTF-16 units reads whatever starts at each position whole, so a comment
/// or string hides everything inside it and the cost stays linear in the text: the editor reruns it on every keystroke in
/// a code block, which a regex per rule plus an overlap check could not keep up with.
public enum CodeTokenizer {
    /// Past this many UTF-16 units a block gets no tokens: coloring it would cost more than a keystroke can wait.
    public static let maximumLength = 2_000_000

    /// The language a fenced code block's info word names (case-insensitive, with aliases), or nil when unknown.
    public static func language(named name: String?) -> CodeLanguage? {
        guard let word = name?.split(whereSeparator: \.isWhitespace).first?.lowercased() else {
            return nil
        }
        return CodeLanguage.Name(rawValue: aliases[word] ?? word).map(CodeLanguage.init)
    }

    /// Tokens in `text`, sorted by location and non-overlapping. Text past `maximumLength` returns [].
    public static func tokens(in text: String, language: CodeLanguage) -> [CodeToken] {
        let length = text.utf16.count
        guard length > 0, length <= maximumLength else {
            return []
        }
        var scanner = CodeScanner(units: Array(text.utf16), spec: LanguageSpec.spec(for: language.name))
        scanner.run()
        return scanner.tokens
    }
}

/// One left-to-right pass over a code block's UTF-16 units.
///
/// Whatever starts at `index` is read whole and skipped, so nothing inside a comment or string is read again. The few
/// lookaheads that can fail (a key's separator, a header's `]`, a hex color) stop at the line's end, so a failed one
/// rereads at most that line once; that is what keeps a keystroke's rescan linear in the block's length.
struct CodeScanner {
    let units: [UInt16]
    let length: Int
    let spec: LanguageSpec
    /// `spec`'s tables, held directly because the main loop reads them at every unit.
    private let starts: [UnitClass]
    private let parts: [Bool]
    private(set) var tokens: [CodeToken] = []
    var index = 0
    /// Whether the current line has had anything but indentation, for constructs only a line's start opens.
    var lineHasContent = false
    /// CSS rule nesting: inside braces a name before `:` is a property; outside, a selector before a pseudo-class.
    var ruleDepth = 0
    /// Where a JavaScript regular expression literal can next start: one that found no closer on its line leaves the
    /// rest of that line to division (`scanRegularExpression`).
    var regexAllowedFrom = 0

    init(units: [UInt16], spec: LanguageSpec) {
        self.units = units
        self.length = units.count
        self.spec = spec
        starts = spec.starts
        parts = spec.parts
    }

    mutating func run() {
        if spec.isMarkup {
            runMarkup()
            return
        }
        while index < length {
            let unit = units[index]
            switch unit < 0x80 ? starts[Int(unit)] : .identifier {
            case .lineBreak:
                lineHasContent = false
                index += 1
            case .blank:
                index += 1
            case .other:
                lineHasContent = true
                index += 1
            case .identifier:
                lineHasContent = true
                scanIdentifier()
            case .digit:
                lineHasContent = true
                scanNumber()
            case .special:
                scanSpecial(unit)
                lineHasContent = true
            }
        }
    }

    /// Records a token and moves past it; every scan ends here or advances `index` itself, so the pass always progresses.
    mutating func emit(_ kind: CodeTokenKind, from start: Int, to end: Int) {
        if end > start {
            tokens.append(CodeToken(range: NSRange(location: start, length: end - start), kind: kind))
        }
        index = max(end, index + 1)
    }

    /// A unit some opener or construct starts with: comments and strings first, so nothing inside them reads as anything
    /// else. A preprocessor `#` reads `lineHasContent` before the caller sets it.
    private mutating func scanSpecial(_ unit: UInt16) {
        if let end = commentEnd() {
            emit(.comment, from: index, to: end)
        } else if let rule = stringRule(at: index) {
            scanString(rule, from: index, contentStart: index + rule.open.count)
        } else if scanExtra(unit) {
            return
        } else if isIdentifierStart(at: index) {
            scanIdentifier()
        } else {
            index += 1
        }
    }

    private func commentEnd() -> Int? {
        for opener in spec.lineComments where matches(opener, at: index) {
            if spec.features.has(.boundedComments), !isCommentBoundary() {
                return nil
            }
            return lineEnd(from: index + opener.count)
        }
        for pair in spec.blockComments where matches(pair.open, at: index) {
            return find(pair.close, from: index + pair.open.count).map { $0 + pair.close.count } ?? length
        }
        return nil
    }

    /// Bash's and YAML's `#` opens a comment only at a word's start: `a#b` and `url#anchor` are text.
    private func isCommentBoundary() -> Bool {
        guard index > 0 else {
            return true
        }
        let previous = units[index - 1]
        return ASCII.isBlank(previous) || ASCII.isLineBreak(previous) || ASCII.commandSeparators.contains(previous)
    }

    // MARK: - Strings

    func stringRule(at position: Int) -> StringRule? {
        for rule in spec.strings where matches(rule.open, at: position) {
            if rule.needsBoundary, position > 0, isIdentifierPart(units[position - 1]) {
                continue
            }
            return rule
        }
        return nil
    }

    /// A string from `start` (its opener or prefix) through its closer; a JSON, YAML, or TOML string before its key
    /// separator is a key instead.
    mutating func scanString(_ rule: StringRule, from start: Int, contentStart: Int) {
        let end = stringEnd(rule, from: contentStart)
        let isKey = !rule.multiline && spec.keySeparator.map { isFollowed(by: $0, at: end) } == true
        emit(isKey ? .key : .string, from: start, to: end)
    }

    /// Past the closer, or the end of the line for an unterminated single-line string, or the end of the text for a
    /// multiline one. An escape skips the unit after it, so a backslash before a line break continues the string.
    func stringEnd(_ rule: StringRule, from contentStart: Int) -> Int {
        var position = contentStart
        while position < length {
            let unit = units[position]
            if unit == ASCII.backslash, rule.escapes {
                position += 2
            } else if unit == rule.closeFirst, matches(rule.close, at: position) {
                return position + rule.close.count
            } else if !rule.multiline, ASCII.isLineBreak(unit) {
                return position
            } else {
                position += 1
            }
        }
        return length
    }

    // MARK: - Numbers and identifiers

    /// Digits with their suffixes (`10px`, `1.5f`, `0xFF`, `1_000`); a digit inside an identifier never gets here,
    /// because identifiers are read whole.
    private mutating func scanNumber() {
        let start = index
        var end = alphanumericEnd(from: start + 1)
        if end + 1 < length, units[end] == ASCII.dot, ASCII.isDigit(units[end + 1]) {
            end = alphanumericEnd(from: end + 2)
        }
        if isExponentSign(at: end, numberStart: start) {
            end = alphanumericEnd(from: end + 1)
        }
        if spec.features.has(.css), end < length, units[end] == ASCII.percent {
            end += 1
        }
        if spec.features.has(.dates) {
            end = dateEnd(from: start, numberEnd: end)
        }
        emit(.number, from: start, to: end)
    }

    /// `1e-5`'s sign: after an exponent `e` and before a digit, where `0x1E-1` subtracts instead.
    private func isExponentSign(at position: Int, numberStart: Int) -> Bool {
        guard position + 1 < length, units[position] == ASCII.plus || units[position] == ASCII.minus,
              ASCII.isDigit(units[position + 1]), units[position - 1] | 0x20 == ASCII.lowercaseE else {
            return false
        }
        return !(units[numberStart] == ASCII.zero && units[numberStart + 1] | 0x20 == ASCII.lowercaseX)
    }

    /// TOML's `1979-05-27T07:32:00Z`: four digits and a dash run on through the date and time as one number.
    private func dateEnd(from start: Int, numberEnd end: Int) -> Int {
        guard end - start == 4, end + 1 < length, units[end] == ASCII.minus, ASCII.isDigit(units[end + 1]) else {
            return end
        }
        var position = end
        while position < length, ASCII.isDigit(units[position]) || ASCII.dateSeparators.contains(units[position]) {
            position += 1
        }
        return position
    }

    private mutating func scanIdentifier() {
        let start = index
        let end = identifierEnd(from: start + 1)
        if spec.features.has(.stringPrefixes), end - start <= 2, isStringPrefix(from: start, to: end),
           let rule = stringRule(at: end) {
            scanString(rule, from: start, contentStart: end + rule.open.count)
        } else if let kind = identifierKind(from: start, to: end) {
            emit(kind, from: start, to: end)
        } else {
            index = end
        }
    }

    /// Python's `f"…"`, `rb'…'`: the prefix colors with its string.
    private func isStringPrefix(from start: Int, to end: Int) -> Bool {
        units[start..<end].allSatisfy { ASCII.stringPrefixLetters.contains($0 | 0x20) }
    }

    /// Letters, `_`, and anything non-ASCII (so `naïve` and `日本` read whole), plus the language's own starts: JS's `$`,
    /// and CSS's `-` before a name (`-webkit-box`, `--accent`) but not before a digit (`-10px`).
    func isIdentifierStart(at position: Int) -> Bool {
        let unit = units[position]
        if ASCII.isLetter(unit) || unit == ASCII.underscore || unit >= 0x80 {
            return true
        }
        guard spec.identifierStarts.contains(unit) else {
            return false
        }
        guard unit == ASCII.minus else {
            return true
        }
        return position + 1 < length && (ASCII.isLetter(units[position + 1]) || ASCII.nameJoiners.contains(units[position + 1]))
    }

    func isIdentifierPart(_ unit: UInt16) -> Bool {
        unit >= 0x80 || parts[Int(unit)]
    }

    // MARK: - Scanning helpers

    func identifierEnd(from start: Int) -> Int {
        var position = start
        while position < length, isIdentifierPart(units[position]) {
            position += 1
        }
        return position
    }

    func alphanumericEnd(from start: Int) -> Int {
        var position = start
        while position < length, ASCII.isLetter(units[position]) || ASCII.isDigit(units[position]) || units[position] == ASCII.underscore {
            position += 1
        }
        return position
    }

    func skipBlanks(from start: Int) -> Int {
        var position = start
        while position < length, ASCII.isBlank(units[position]) {
            position += 1
        }
        return position
    }

    func lineEnd(from start: Int) -> Int {
        var position = start
        while position < length, !ASCII.isLineBreak(units[position]) {
            position += 1
        }
        return position
    }

    /// The first `unit` before the line ends, or nil; bounding the search by the line keeps a failed lookahead cheap.
    func firstOnLine(_ unit: UInt16, from start: Int) -> Int? {
        var position = start
        while position < length, !ASCII.isLineBreak(units[position]) {
            if units[position] == unit {
                return position
            }
            position += 1
        }
        return nil
    }

    func matches(_ pattern: [UInt16], at position: Int) -> Bool {
        guard position + pattern.count <= length else {
            return false
        }
        for offset in 0..<pattern.count where units[position + offset] != pattern[offset] {
            return false
        }
        return true
    }

    func find(_ pattern: [UInt16], from start: Int) -> Int? {
        guard let first = pattern.first else {
            return nil
        }
        var position = start
        while position < length {
            if units[position] == first, matches(pattern, at: position) {
                return position
            }
            position += 1
        }
        return nil
    }

    /// Whether `separator` comes next past blanks, and not doubled: TOML's `==` and CSS's `::before` aren't separators.
    func isFollowed(by separator: UInt16, at position: Int) -> Bool {
        let next = skipBlanks(from: position)
        guard next < length, units[next] == separator else {
            return false
        }
        return next + 1 == length || units[next + 1] != separator
    }
}

/// The ASCII code units the scanner compares against.
enum ASCII {
    static let tab: UInt16 = 0x09
    static let newline: UInt16 = 0x0A
    static let carriageReturn: UInt16 = 0x0D
    static let space: UInt16 = 0x20
    static let bang: UInt16 = 0x21
    static let quote: UInt16 = 0x22
    static let hash: UInt16 = 0x23
    static let dollar: UInt16 = 0x24
    static let percent: UInt16 = 0x25
    static let ampersand: UInt16 = 0x26
    static let apostrophe: UInt16 = 0x27
    static let leftParen: UInt16 = 0x28
    static let rightParen: UInt16 = 0x29
    static let asterisk: UInt16 = 0x2A
    static let plus: UInt16 = 0x2B
    static let comma: UInt16 = 0x2C
    static let minus: UInt16 = 0x2D
    static let dot: UInt16 = 0x2E
    static let slash: UInt16 = 0x2F
    static let zero: UInt16 = 0x30
    static let colon: UInt16 = 0x3A
    static let semicolon: UInt16 = 0x3B
    static let lessThan: UInt16 = 0x3C
    static let equals: UInt16 = 0x3D
    static let greaterThan: UInt16 = 0x3E
    static let question: UInt16 = 0x3F
    static let atSign: UInt16 = 0x40
    static let leftBracket: UInt16 = 0x5B
    static let backslash: UInt16 = 0x5C
    static let rightBracket: UInt16 = 0x5D
    static let underscore: UInt16 = 0x5F
    static let backtick: UInt16 = 0x60
    static let lowercaseE: UInt16 = 0x65
    static let lowercaseX: UInt16 = 0x78
    static let leftBrace: UInt16 = 0x7B
    static let rightBrace: UInt16 = 0x7D
    static let tilde: UInt16 = 0x7E

    /// Bash's `;`, `|`, `&`, and `(`, after which a word starts.
    static let commandSeparators: [UInt16] = [0x3B, 0x7C, 0x26, 0x28]
    /// `-`, `:`, `.`, `+`, `T`, and `Z`, which join a TOML date and time.
    static let dateSeparators: [UInt16] = [0x2D, 0x3A, 0x2E, 0x2B, 0x54, 0x5A]
    /// `-` and `_`, which may follow a CSS name's leading `-`.
    static let nameJoiners: [UInt16] = [0x2D, 0x5F]
    /// Python's string prefixes, lowercased: `r`, `b`, `f`, `u`.
    static let stringPrefixLetters: [UInt16] = [0x72, 0x62, 0x66, 0x75]

    static func isDigit(_ unit: UInt16) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }

    static func isLetter(_ unit: UInt16) -> Bool {
        let lowercased = unit | 0x20
        return lowercased >= 0x61 && lowercased <= 0x7A
    }

    static func isHexDigit(_ unit: UInt16) -> Bool {
        let lowercased = unit | 0x20
        return isDigit(unit) || (lowercased >= 0x61 && lowercased <= 0x66)
    }

    static func isBlank(_ unit: UInt16) -> Bool {
        unit == space || unit == tab || unit == 0x0B || unit == 0x0C
    }

    static func isLineBreak(_ unit: UInt16) -> Bool {
        unit == newline || unit == carriageReturn
    }
}
