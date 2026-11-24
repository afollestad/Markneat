import Foundation

extension InlineOrigin {
    /// Which ends of a run `keptEnds` may keep: an edit's own (both), or a slice's, which holds only one end of the run it
    /// cuts and must not take bytes from the other that happen to show the same. With both, an edit at the run's start
    /// can still match its text against the start (`x_y` left where `x\_y, x_y` was cut down): the bytes kept then
    /// show the same text written another way.
    public enum Ends: Sendable {
        case both
        case start
        case end
    }

    /// The parts of a plain-text run (one with no styles inside) that still show as they did after an edit, each with
    /// the exact source that shows it. The run's text was `shown`, written as `source`; it's now `edited`.
    ///
    /// Its untouched start and end keep their bytes, which written afresh from their text would come out escaped
    /// differently or not at all: a formula's `\{` or `\,`, a wiki link's `_`, an `&nbsp;`. Only what changed between
    /// them is written anew. A kept start doesn't end on a literal `\`, which the serializer couldn't keep there
    /// (`usableOrigins`); other punctuation stays, and where new text beside it makes syntax of it, saving tries again
    /// with it written afresh (`trimmingPunctuation`). Display ranges are relative
    /// to the run's start, in UTF-16 units. Nothing comes back where the source can't be matched to the text character
    /// by character.
    public static func keptEnds(source: String, shown: String, edited: String, ends: Ends = .both) -> [InlineOrigin] {
        let old = Array(shown.utf16)
        let new = Array(edited.utf16)
        var prefix = 0
        while ends != .end, prefix < min(old.count, new.count), old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while ends != .start, suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
            suffix += 1
        }
        // Spaces the parser trimmed from a paragraph's end are in its last run's source and not its text; left out, they'd
        // be trimmed when written anyway.
        var source = Substring(source)
        if shown.unicodeScalars.last.map({ $0 != " " && $0 != "\t" }) ?? true {
            while source.last == " " || source.last == "\t" {
                source.removeLast()
            }
        }
        guard prefix > 0 || suffix > 0, let units = alignment(source: String(source), shown: shown) else {
            return []
        }
        let text = String(source)
        var kept: [InlineOrigin] = []
        // The longest start ending on a boundary, and the longest end starting on one, short of the punctuation that
        // can't be kept there, found by binary search: a long run has hundreds of thousands of boundaries. (Boundary
        // `index` falls between units `index - 1` and `index`.)
        var start = Self.firstBoundary(in: units) { $0.shown > prefix } - 1
        while start > 0, units[start - 1].literal == "\\" {
            start -= 1
        }
        if start > 0 {
            kept.append(InlineOrigin(displayRange: 0..<units[start].shown, source: String(text[..<units[start].source])))
        }
        let firstEnd = Self.firstBoundary(in: units) { $0.shown >= old.count - suffix }
        if firstEnd < units.count - 1 {
            let length = old.count - units[firstEnd].shown
            kept.append(InlineOrigin(displayRange: (new.count - length)..<new.count, source: String(text[units[firstEnd].source...])))
        }
        return kept
    }

    /// The first of `boundaries` that `isPast`, which holds for all after it too; their count when none does.
    private static func firstBoundary(in boundaries: [Boundary], where isPast: (Boundary) -> Bool) -> Int {
        var low = 0
        var high = boundaries.count
        while low < high {
            let middle = (low + high) / 2
            if isPast(boundaries[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }

    /// This origin (showing `shown`) without the literal punctuation at its start and its end, as `start` and `end` ask:
    /// for a save's second try, where a run's kept punctuation met new text and read as syntax there (`a <` and `b >`
    /// around a deleted space making a tag), which written afresh is escaped as it needs. `nil` when nothing is left, and
    /// the origin itself when its source can't be matched to its text.
    public func trimmingPunctuation(shown: String, start: Bool, end: Bool) -> InlineOrigin? {
        guard let units = Self.alignment(source: source, shown: shown), units.count > 1 else {
            return self
        }
        var first = 0
        while start, first < units.count - 1, units[first].isLiteralPunctuation {
            first += 1
        }
        var last = units.count - 1
        while end, last > first, units[last - 1].isLiteralPunctuation {
            last -= 1
        }
        guard first < last else {
            return nil
        }
        let range = (displayRange.lowerBound + units[first].shown)..<(displayRange.lowerBound + units[last].shown)
        return InlineOrigin(displayRange: range, source: String(source[units[first].source..<units[last].source]))
    }

    /// A place where a start of `shown` (at `shown`, in UTF-16 units) is shown by a start of `source` (up to `source`), and
    /// the unit from it on, when that's one literal character (not `\(` or `&lt;`).
    struct Boundary {
        let shown: Int
        let source: String.Index
        var literal: Unicode.Scalar?

        /// Whether the unit from here on is a literal ASCII punctuation character.
        var isLiteralPunctuation: Bool {
            literal.map(InlineOrigin.isEscapable) ?? false
        }
    }

    /// The places where a start of `shown` is shown by a start of `source`, reading the source as cmark reads plain text:
    /// a backslash escape shows the character it escapes, an entity what it stands for, and any other character itself.
    /// The last one is the end of both. `nil` when the two part ways.
    static func alignment(source: String, shown: String) -> [Boundary]? {
        let scalars = Array(source.unicodeScalars)
        let display = Array(shown.unicodeScalars)
        var index = source.unicodeScalars.startIndex
        var boundaries = [Boundary(shown: 0, source: index)]
        var entities: [String: [Unicode.Scalar]] = [:]
        var position = 0
        var shownPosition = 0
        var offset = 0
        boundaries.reserveCapacity(scalars.count + 1)
        // A character at a time, with no array for what each shows: a long paragraph's run is aligned on every keystroke.
        func shows(_ scalar: Unicode.Scalar) -> Bool {
            guard shownPosition < display.count, display[shownPosition] == scalar else {
                return false
            }
            shownPosition += 1
            offset += scalar.utf16.count
            return true
        }
        while position < scalars.count {
            var consumed = 1
            if scalars[position] == "\\", position + 1 < scalars.count, isEscapable(scalars[position + 1]) {
                consumed = 2
                guard shows(scalars[position + 1]) else {
                    return nil
                }
            } else if scalars[position] == "&", let entity = entity(in: scalars, at: position, memo: &entities) {
                consumed = entity.length
                for scalar in entity.shows {
                    guard shows(scalar) else {
                        return nil
                    }
                }
            } else {
                boundaries[boundaries.count - 1].literal = scalars[position]
                guard shows(scalars[position]) else {
                    return nil
                }
            }
            position += consumed
            index = source.unicodeScalars.index(index, offsetBy: consumed)
            boundaries.append(Boundary(shown: offset, source: index))
        }
        return shownPosition == display.count ? boundaries : nil
    }

    /// `MarkdownEscaper.escapable` by code point: it's all ASCII, and looked up for every character of a run on every
    /// keystroke.
    private static let escapableASCII: [Bool] = (0..<128).map { code in
        MarkdownEscaper.escapable.contains(Character(Unicode.Scalar(UInt8(code))))
    }

    fileprivate static func isEscapable(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 128 && escapableASCII[Int(scalar.value)]
    }

    /// The entity starting at `start` (`&name;`, `&#123;`, `&#x7B;`), if it is one: how many scalars it takes, and what
    /// it shows. Named ones are read by cmark, whose list is the one that counts.
    private static func entity(
        in scalars: [Unicode.Scalar],
        at start: Int,
        memo: inout [String: [Unicode.Scalar]]
    ) -> (length: Int, shows: [Unicode.Scalar])? {
        guard let end = scalars[(start + 1)...].prefix(32).firstIndex(of: ";") else {
            return nil
        }
        if let number = numericEntity(scalars[(start + 1)..<end]) {
            return (end - start + 1, [number])
        }
        // A name is letters and digits: a bare `&` with a `;` further on (`R&D … &amp;`) isn't one, nor all it spans.
        let isName = scalars[(start + 1)..<end].allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
        guard end > start + 1, isName else {
            return nil
        }
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars[start...end])
        let candidate = String(text)
        if memo[candidate] == nil {
            let read = InlineParser.parse(Array(candidate.utf8), references: ReferenceTable()).text
            memo[candidate] = read == candidate ? [] : Array(read.unicodeScalars)
        }
        guard let shows = memo[candidate], !shows.isEmpty else {
            return nil
        }
        return (end - start + 1, shows)
    }

    /// What a numeric reference (`#123`, `#x7B`, between `&` and `;`) shows, read as CommonMark does (up to 7 decimal or
    /// 6 hex digits; an invalid code point shows U+FFFD), without a parser: entities are often many and all different.
    private static func numericEntity(_ body: ArraySlice<Unicode.Scalar>) -> Unicode.Scalar? {
        guard body.first == "#" else {
            return nil
        }
        let isHex = body.dropFirst().first == "x" || body.dropFirst().first == "X"
        let digits = String(String.UnicodeScalarView(body.dropFirst(isHex ? 2 : 1)))
        guard !digits.isEmpty, digits.count <= (isHex ? 6 : 7), digits.allSatisfy({ $0.isASCII && (isHex ? $0.isHexDigit : $0.isNumber) }),
              let value = UInt32(digits, radix: isHex ? 16 : 10) else {
            return nil
        }
        return value == 0 ? "\u{FFFD}" : Unicode.Scalar(value) ?? "\u{FFFD}"
    }
}
