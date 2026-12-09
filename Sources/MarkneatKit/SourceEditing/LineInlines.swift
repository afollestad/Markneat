import Foundation

/// The styled runs on one source line, paired the way CommonMark pairs delimiters (left- and right-flanking runs, the
/// rule of three) but within the line alone: what source mode's inline formats wrap, split, and take off.
struct LineInlines {
    struct Pair {
        let format: InlineFormat
        let open: Range<Int>
        let close: Range<Int>

        var content: Range<Int> {
            open.upperBound..<close.lowerBound
        }
    }

    struct CodeSpan {
        let whole: Range<Int>
        let content: Range<Int>
    }

    private(set) var pairs: [Pair] = []
    private(set) var codeSpans: [CodeSpan] = []
    /// Unescaped `|`s outside code, where a table row's cells part.
    private(set) var pipes: [Int] = []

    init(_ units: [UInt16], in range: Range<Int>) {
        var runs: [Run] = []
        var tags: [Tag] = []
        var index = range.lowerBound
        while index < range.upperBound {
            let unit = units[index]
            switch unit {
            case 0x5C where index + 1 < range.upperBound && Self.isPunctuation(units[index + 1]):
                index += 2
            case 0x60:
                index = codeSpan(at: index, in: units, until: range.upperBound)
            case 0x2A, 0x5F, 0x7E:
                var end = index
                while end < range.upperBound, units[end] == unit {
                    end += 1
                }
                runs.append(Run(units, index..<end, in: range))
                index = end
            case 0x3C:
                index = angle(at: index, in: units, until: range.upperBound, tags: &tags)
            case 0x5D where index + 1 < range.upperBound && units[index + 1] == 0x28:
                // A link's destination: no styles in it.
                index = units[(index + 1)..<range.upperBound].firstIndex(of: 0x29).map { $0 + 1 } ?? index + 1
            case 0x7C:
                pipes.append(index)
                index += 1
            default:
                index += 1
            }
        }
        pairEmphasis(&runs)
        pairTags(tags)
        pairs.sort { $0.open.lowerBound < $1.open.lowerBound }
    }

    /// An HTML tag that opens or closes a format.
    private struct Tag {
        let name: String
        let isClosing: Bool
        let format: InlineFormat?
        let range: Range<Int>
    }

    /// Reads the `<` at `start` as an autolink or a tag, which no style goes into, or else as text. Returns where scanning
    /// goes on.
    private func angle(at start: Int, in units: [UInt16], until limit: Int, tags: inout [Tag]) -> Int {
        guard let close = units[start..<limit].firstIndex(of: 0x3E), close > start + 1 else {
            return start + 1
        }
        let source = String(decoding: units[start...close], as: UTF16.self)
        let inner = source.dropFirst().dropLast()
        if inner.contains("://") || (inner.contains("@") && !inner.contains(" ")) {
            return close + 1
        }
        guard let tag = HTMLTag(source) else {
            return start + 1
        }
        let format: InlineFormat? = switch HTMLInlinePairer.pairedStyle(of: tag) {
        case .strong: .bold
        case .emphasis: .italic
        case .strikethrough: .strikethrough
        case .underline: .underline
        case .code, .link, nil: nil
        }
        if format != nil, !tag.isSelfClosing {
            tags.append(Tag(name: tag.name, isClosing: tag.isClosing, format: format, range: start..<(close + 1)))
        }
        return close + 1
    }

    /// The code span the backticks at `start` open, recorded; returns where scanning goes on.
    private mutating func codeSpan(at start: Int, in units: [UInt16], until limit: Int) -> Int {
        var end = start
        while end < limit, units[end] == 0x60 {
            end += 1
        }
        let length = end - start
        var scan = end
        while scan < limit {
            guard units[scan] == 0x60 else {
                scan += 1
                continue
            }
            var close = scan
            while close < limit, units[close] == 0x60 {
                close += 1
            }
            if close - scan == length {
                codeSpans.append(CodeSpan(whole: start..<close, content: end..<scan))
                return close
            }
            scan = close
        }
        return end
    }

    /// A run of `*`, `_`, or `~`: what's left of it to pair, from both ends.
    private struct Run {
        let character: UInt16
        let length: Int
        var lower: Int
        var upper: Int
        let canOpen: Bool
        let canClose: Bool

        var remaining: Int {
            upper - lower
        }

        init(_ units: [UInt16], _ range: Range<Int>, in line: Range<Int>) {
            character = units[range.lowerBound]
            length = range.count
            lower = range.lowerBound
            upper = range.upperBound
            let before = range.lowerBound > line.lowerBound ? units[range.lowerBound - 1] : 0x20
            let after = range.upperBound < line.upperBound ? units[range.upperBound] : 0x20
            let left = !LineInlines.isWhitespace(after)
                && (!LineInlines.isPunctuation(after) || LineInlines.isWhitespace(before) || LineInlines.isPunctuation(before))
            let right = !LineInlines.isWhitespace(before)
                && (!LineInlines.isPunctuation(before) || LineInlines.isWhitespace(after) || LineInlines.isPunctuation(after))
            if character == 0x5F {
                canOpen = left && (!right || LineInlines.isPunctuation(before))
                canClose = right && (!left || LineInlines.isPunctuation(after))
            } else {
                canOpen = left
                canClose = right
            }
        }
    }

    private mutating func pairEmphasis(_ runs: inout [Run]) {
        var openers: [Int] = []
        for index in runs.indices {
            if runs[index].canClose {
                var candidate = openers.count - 1
                while runs[index].remaining > 0, candidate >= 0 {
                    let opener = runs[openers[candidate]]
                    let closer = runs[index]
                    guard let use = Self.use(opener: opener, closer: closer) else {
                        candidate -= 1
                        continue
                    }
                    let format: InlineFormat = opener.character == 0x7E ? .strikethrough : use == 2 ? .bold : .italic
                    pairs.append(Pair(format: format, open: (opener.upper - use)..<opener.upper, close: closer.lower..<(closer.lower + use)))
                    runs[openers[candidate]].upper -= use
                    runs[index].lower += use
                    // Delimiters between them can no longer open anything.
                    openers.removeSubrange((candidate + 1)...)
                    if runs[openers[candidate]].remaining == 0 {
                        openers.remove(at: candidate)
                    }
                    candidate = openers.count - 1
                }
            }
            if runs[index].canOpen, runs[index].remaining > 0 {
                openers.append(index)
            }
        }
    }

    /// How many delimiters `opener` and `closer` pair with, or nil when they can't.
    private static func use(opener: Run, closer: Run) -> Int? {
        guard opener.character == closer.character, opener.remaining > 0 else {
            return nil
        }
        if opener.character == 0x7E {
            // GFM: `~` or `~~`, the same on both ends.
            return opener.length == closer.length && opener.length <= 2 && opener.remaining == closer.remaining ? opener.remaining : nil
        }
        if opener.canClose || closer.canOpen, (opener.length + closer.length) % 3 == 0, opener.length % 3 != 0 || closer.length % 3 != 0 {
            return nil
        }
        return opener.remaining >= 2 && closer.remaining >= 2 ? 2 : 1
    }

    private mutating func pairTags(_ tags: [Tag]) {
        var open: [String: [Range<Int>]] = [:]
        for tag in tags {
            guard let format = tag.format else {
                continue
            }
            if tag.isClosing {
                if let opening = open[tag.name]?.popLast() {
                    pairs.append(Pair(format: format, open: opening, close: tag.range))
                }
            } else {
                open[tag.name, default: []].append(tag.range)
            }
        }
    }

    /// The innermost pair of `format` whose text holds `range`.
    func innermost(_ format: InlineFormat, holding range: Range<Int>) -> Pair? {
        pairs.filter { $0.format == format && $0.content.lowerBound <= range.lowerBound && range.upperBound <= $0.content.upperBound }
            .min { $0.content.count < $1.content.count }
    }

    /// Where the text in `gap`, which runs from a pair's opening delimiter to `range`, ends: before the spaces and the
    /// opening delimiters of pairs around `range` (`*a **b***`'s `**`, with italic coming off `b`).
    func textEnd(of gap: Range<Int>, before range: Range<Int>, in units: [UInt16]) -> Int {
        var index = gap.upperBound
        while index > gap.lowerBound {
            if LineInlines.isWhitespace(units[index - 1]) {
                index -= 1
            } else if let pair = pairs.first(where: { $0.open.upperBound == index && holds($0, range) }) {
                index = pair.open.lowerBound
            } else {
                break
            }
        }
        return index
    }

    /// Where the text in `gap`, which runs from `range` to a pair's closing delimiter, starts: past the spaces and the
    /// closing delimiters of pairs around `range`.
    func textStart(of gap: Range<Int>, after range: Range<Int>, in units: [UInt16]) -> Int {
        var index = gap.lowerBound
        while index < gap.upperBound {
            if LineInlines.isWhitespace(units[index]) {
                index += 1
            } else if let pair = pairs.first(where: { $0.close.lowerBound == index && holds($0, range) }) {
                index = pair.close.upperBound
            } else {
                break
            }
        }
        return index
    }

    private func holds(_ pair: Pair, _ range: Range<Int>) -> Bool {
        pair.content.lowerBound <= range.lowerBound && range.upperBound <= pair.content.upperBound
    }

    /// `range` stepped inside the delimiters at its ends: of pairs it starts and ends on (`***x***` selected whole is
    /// `x`), and of a pair holding its other end (`one**` once a selection over two lines has been made bold).
    func inside(_ range: Range<Int>) -> Range<Int> {
        var range = range
        while true {
            if let pair = pairs.first(where: { $0.open.lowerBound == range.lowerBound && $0.close.upperBound == range.upperBound }) {
                range = pair.content
            } else if let pair = pairs.first(where: { $0.close.upperBound == range.upperBound && $0.open.upperBound <= range.lowerBound }),
                      pair.close.lowerBound >= range.lowerBound {
                range = range.lowerBound..<pair.close.lowerBound
            } else if let pair = pairs.first(where: { $0.open.lowerBound == range.lowerBound && $0.close.lowerBound >= range.upperBound }),
                      pair.open.upperBound <= range.upperBound {
                range = pair.open.upperBound..<range.upperBound
            } else {
                return range
            }
        }
    }

    /// The code span `range` is, whole, or lies in the text of.
    func codeSpan(covering range: Range<Int>) -> CodeSpan? {
        codeSpans.first { $0.whole == range || ($0.content.lowerBound <= range.lowerBound && range.upperBound <= $0.content.upperBound) }
    }

    /// The code span `location` is inside, past its opening backticks and before its closing ones.
    func codeSpan(containing location: Int) -> CodeSpan? {
        codeSpans.first { $0.whole.lowerBound < location && location < $0.whole.upperBound }
    }

    static func isWhitespace(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else {
            return false
        }
        return scalar.properties.isWhitespace
    }

    static func isPunctuation(_ unit: UInt16) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else {
            return false
        }
        if scalar.isASCII {
            return (0x21...0x2F).contains(unit) || (0x3A...0x40).contains(unit) || (0x5B...0x60).contains(unit) || (0x7B...0x7E).contains(unit)
        }
        return CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)
    }
}
