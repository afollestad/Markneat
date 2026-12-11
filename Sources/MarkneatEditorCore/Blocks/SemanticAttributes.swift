import MarkneatKit

/// What a block's text means, carried on its attributed string beside how it looks: one attribute per inline span
/// (`spanKey(_:)`), one per run whose exact Markdown is known (`origin`), a marker on the zero-width space an empty
/// block shows (`placeholder`), one on the break after each of a table row's cells (`cellEnd`), and one on a rendered
/// note's link back (`footnoteBacklink`). Presentation (fonts, colors) is derived from them
/// (`BlockRenderer.applyPresentation`), and `InlineExtractor` rebuilds the block's `InlineContent` from them after an
/// edit.
///
/// Each span is its own key holding a `SpanToken`, so typed text joins exactly the spans the typing rules give it
/// (`TextBlockView+Typing.swift`), and two spans of the same style side by side stay two.
nonisolated package enum SemanticAttributes {
    package static let spanPrefix = "markneat.span."
    package static let origin = NSAttributedString.Key("markneat.origin")
    package static let placeholder = NSAttributedString.Key("markneat.placeholder")
    /// The line break ending each of a table row's cells, which is no text of the cell's: it ends the paragraph its
    /// column's `NSTextTableBlock` lays out.
    package static let cellEnd = NSAttributedString.Key("markneat.cellEnd")
    /// The link back from a footnote shown rendered to where it's named, holding the note's label as written.
    package static let footnoteBacklink = NSAttributedString.Key("markneat.footnoteBacklink")

    package static func spanKey(_ number: Int) -> NSAttributedString.Key {
        NSAttributedString.Key(spanPrefix + String(number))
    }

    package static func isSpanKey(_ key: NSAttributedString.Key) -> Bool {
        key.rawValue.hasPrefix(spanPrefix)
    }
}

/// One inline span's style, the value of its span key. Compared by identity, so a run of it is one span.
nonisolated package final class SpanToken: NSObject, @unchecked Sendable {
    package let style: InlineStyle
    /// Whether it was turned on for typing at the caret (Format ▸ with nothing selected): a deletion of what was typed
    /// with it leaves it for typing on, as AppKit does (`TextBlockView.dropStylesDeletedWhole(at:)`), until the block is
    /// shown afresh from the model, or it's turned off again (`toggleTypingStyle`). Read and set on the main actor only.
    package var isTurnedOn: Bool

    package init(_ style: InlineStyle, isTurnedOn: Bool = false) {
        self.style = style
        self.isTurnedOn = isTurnedOn
    }
}

/// A run whose Markdown source is known exactly, the value of `SemanticAttributes.origin`. It still applies only while
/// the run reads as `text` did, with the spans inside it it had (`spans`, relative to its start): an edit inside it,
/// even one that retypes the same characters under other styles, drops it, and saving regenerates that run's Markdown
/// (all but a plain-text run's untouched start and end, `InlineExtractor.keptEnds(of:ends:in:spans:)`).
nonisolated package final class OriginToken: NSObject, @unchecked Sendable {
    package let text: String
    package let source: String
    package let spans: Set<InlineSpan>

    package init(text: String, source: String, spans: Set<InlineSpan>) {
        self.text = text
        self.source = source
        self.spans = spans
    }
}

/// Rebuilds a block's content from its edited text: spans from span keys, origins that still read as they did, and the
/// placeholder of an empty block left out.
nonisolated package enum InlineExtractor {
    package static func inline(from text: NSAttributedString) -> InlineContent {
        let kept = withoutPlaceholder(text)
        var spans = Runs<SpanToken>()
        var origins = Runs<OriginToken>()
        enumerateTokens(in: kept) { token, run in
            if let token = token as? SpanToken {
                spans.extend(token, run)
            } else if let token = token as? OriginToken {
                origins.extend(token, run)
            }
        }
        let (string, units) = native(kept)
        var inlineSpans: [InlineSpan] = []
        var hardBreaks = Set<Int>()
        var placed = Set<ObjectIdentifier>()
        // A line break, an image or a footnote marker is one character, whatever else its key has come to cover; saving
        // writes it as its own syntax, which would swallow more. Only a character carrying one is one: the text can hold
        // a literal U+2028 or U+FFFC that isn't.
        for (token, range) in spans.list {
            guard let character = Self.character(of: token.style), !placed.contains(ObjectIdentifier(token)),
                  let offset = range.first(where: { units[$0] == character }) else {
                continue
            }
            placed.insert(ObjectIdentifier(token))
            inlineSpans.append(InlineSpan(offset..<(offset + 1), token.style))
            if case .hardBreak = token.style {
                hardBreaks.insert(offset)
            }
        }
        for (token, range) in spans.list where Self.character(of: token.style) == nil {
            // A code span can't hold a line break (CommonMark reads one there as a space): one typed in it ends the
            // span there, and the text after is code again.
            let isCode = if case .code = token.style { true } else { false }
            let pieces = isCode ? Self.pieces(of: range, around: hardBreaks) : [range]
            inlineSpans += pieces.map { InlineSpan($0, token.style) }
        }
        inlineSpans = Self.joiningTouchingCode(inlineSpans)
        inlineSpans.sort { ($0.range.lowerBound, -$0.range.upperBound) < ($1.range.lowerBound, -$1.range.upperBound) }
        let runs = origins.list.sorted { $0.range.lowerBound < $1.range.lowerBound }
        return InlineContent(text: string, spans: inlineSpans, origins: inlineOrigins(runs, units: units, spans: inlineSpans))
    }

    /// Calls `body` with each span key's and the origin key's value over each run of `text` holding one, read through
    /// Core Foundation: bridging each run's attributes to a Swift dictionary cost a long paragraph's keystroke
    /// milliseconds. Runs come as stored, not joined into the longest each token covers (`Runs` joins them).
    private static func enumerateTokens(in text: NSAttributedString, _ body: (AnyObject, Range<Int>) -> Void) {
        let attributed = text as CFAttributedString
        let length = CFAttributedStringGetLength(attributed)
        let prefix = SemanticAttributes.spanPrefix as CFString
        let origin = SemanticAttributes.origin.rawValue as CFString
        var keys: [UnsafeRawPointer?] = []
        var values: [UnsafeRawPointer?] = []
        var location = 0
        while location < length {
            var range = CFRange()
            guard let attributes = CFAttributedStringGetAttributes(attributed, location, &range), range.length > 0 else {
                break
            }
            location = range.location + range.length
            let count = CFDictionaryGetCount(attributes)
            if keys.count < count {
                keys = Array(repeating: nil, count: count)
                values = Array(repeating: nil, count: count)
            }
            keys.withUnsafeMutableBufferPointer { keys in
                values.withUnsafeMutableBufferPointer { values in
                    CFDictionaryGetKeysAndValues(attributes, keys.baseAddress, values.baseAddress)
                    let run = range.location..<location
                    for index in 0..<count {
                        guard let key = keys[index], let value = values[index] else {
                            continue
                        }
                        let name = Unmanaged<CFString>.fromOpaque(key).takeUnretainedValue()
                        if CFStringHasPrefix(name, prefix) || CFEqual(name, origin) {
                            body(Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue(), run)
                        }
                    }
                }
            }
        }
    }

    /// `text`'s characters as a native string and its UTF-16 units, which match it unit for unit (a lone surrogate
    /// reads as U+FFFD in both): the bridged `string` is read through Objective-C a character at a time, by every pass
    /// a long block's text goes through after a keystroke (comparing it, counting its words, saving it).
    package static func native(_ text: NSAttributedString) -> (string: String, units: [UInt16]) {
        let string = text.string as NSString
        let length = string.length
        guard length > 0 else {
            return ("", [])
        }
        var units = [UInt16](unsafeUninitializedCapacity: length) { buffer, count in
            if let base = buffer.baseAddress {
                string.getCharacters(base, range: NSRange(location: 0, length: length))
            }
            count = length
        }
        var index = 0
        while index < length {
            let unit = units[index]
            if UTF16.isLeadSurrogate(unit), index + 1 < length, UTF16.isTrailSurrogate(units[index + 1]) {
                index += 2
                continue
            }
            if UTF16.isLeadSurrogate(unit) || UTF16.isTrailSurrogate(unit) {
                units[index] = 0xFFFD
            }
            index += 1
        }
        return (String(decoding: units, as: UTF16.self), units)
    }

    /// The origins that still stand for their runs: whole, where a run reads as it did with the spans it had; or, for a
    /// plain-text run edited inside, its untouched ends. A run text was typed into without its origin comes in pieces,
    /// the first holding the run's start and the last its end.
    private static func inlineOrigins(_ runs: [(token: OriginToken, range: Range<Int>)], units: [UInt16], spans: [InlineSpan]) -> [InlineOrigin] {
        let inside = spansInside(runs.map(\.range), spans)
        var pieces: [ObjectIdentifier: (first: Int, last: Int)] = [:]
        for (index, run) in runs.enumerated() {
            let key = ObjectIdentifier(run.token)
            pieces[key] = (pieces[key]?.first ?? index, index)
        }
        return runs.enumerated().flatMap { index, run -> [InlineOrigin] in
            if units[run.range].elementsEqual(run.token.text.utf16), inside[index] == run.token.spans {
                return [InlineOrigin(displayRange: run.range, source: run.token.source)]
            }
            guard let piece = pieces[ObjectIdentifier(run.token)] else {
                return []
            }
            let ends: InlineOrigin.Ends
            switch (index == piece.first, index == piece.last) {
            case (true, true):
                ends = .both
            case (true, false):
                ends = .start
            case (false, true):
                ends = .end
            case (false, false):
                return []
            }
            return keptEnds(of: run, ends: ends, in: units, spans: spans)
        }
    }

    /// For a plain-text run edited inside: the source of its untouched start and end (`InlineOrigin.keptEnds`), as far as
    /// this piece of it holds them, where no span has come to cover them, so only what was typed or deleted is written
    /// anew.
    private static func keptEnds(
        of run: (token: OriginToken, range: Range<Int>),
        ends: InlineOrigin.Ends,
        in units: [UInt16],
        spans: [InlineSpan]
    ) -> [InlineOrigin] {
        guard run.token.spans.isEmpty else {
            return []
        }
        let edited = String(decoding: units[run.range], as: UTF16.self)
        return InlineOrigin.keptEnds(source: run.token.source, shown: run.token.text, edited: edited, ends: ends).compactMap { end in
            let range = (end.displayRange.lowerBound + run.range.lowerBound)..<(end.displayRange.upperBound + run.range.lowerBound)
            guard !spans.contains(where: { $0.range.overlaps(range) }) else {
                return nil
            }
            return InlineOrigin(displayRange: range, source: end.source)
        }
    }

    /// The text in `text` still showing as a run read from the file showed it: each run's untouched start and end, as
    /// `inlineOrigins` keeps a plain-text run's, for a styled run too, whose origin an edit inside drops. A delimiter
    /// there is the author's, escaped or not, which input rules leave as it is (`InputRules.match`).
    package static func untouchedText(in text: NSAttributedString) -> [Range<Int>] {
        var origins = Runs<OriginToken>()
        text.enumerateAttribute(SemanticAttributes.origin, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let token = value as? OriginToken {
                origins.extend(token, range.location..<NSMaxRange(range))
            }
        }
        let units = Array(text.string.utf16)
        var pieces: [ObjectIdentifier: (first: Int, last: Int)] = [:]
        for (index, run) in origins.list.enumerated() {
            let key = ObjectIdentifier(run.token)
            pieces[key] = (pieces[key]?.first ?? index, index)
        }
        var starts: [ObjectIdentifier: Int] = [:]
        return origins.list.enumerated().flatMap { index, run -> [Range<Int>] in
            let key = ObjectIdentifier(run.token)
            let shown = Array(run.token.text.utf16)
            let piece = units[run.range]
            var untouched: [Range<Int>] = []
            // The first piece holds the run's start, and the last its end, which stops short of the start: text typed
            // into the run can end as the run's text before it did (`(note)` + ` [l](u)`), and is the person's.
            var start = 0
            if pieces[key]?.first == index {
                start = zip(shown, piece).prefix { $0 == $1 }.count
                starts[key] = start
                untouched.append(run.range.lowerBound..<(run.range.lowerBound + start))
            }
            if pieces[key]?.last == index {
                let limit = min(shown.count - (starts[key] ?? 0), piece.count - start)
                let end = zip(shown.reversed(), piece.reversed()).prefix(limit).prefix { $0 == $1 }.count
                untouched.append((run.range.upperBound - end)..<run.range.upperBound)
            }
            return untouched.filter { !$0.isEmpty }
        }
    }

    /// The spans lying wholly inside each of `ranges` (sorted and apart, as origins are), relative to its start: what
    /// an origin's source reads as, which its run must still be for the source to stand for it. A binary search per
    /// span, since a long paragraph has thousands of both.
    package static func spansInside(_ ranges: [Range<Int>], _ spans: [InlineSpan]) -> [Set<InlineSpan>] {
        var inside = [Set<InlineSpan>](repeating: [], count: ranges.count)
        for span in spans {
            var low = 0
            var high = ranges.count
            // The first range starting after the span; the one before it is the only one that can hold it.
            while low < high {
                let middle = (low + high) / 2
                if ranges[middle].lowerBound <= span.range.lowerBound {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            guard low > 0, span.range.upperBound <= ranges[low - 1].upperBound else {
                continue
            }
            let start = ranges[low - 1].lowerBound
            inside[low - 1].insert(InlineSpan((span.range.lowerBound - start)..<(span.range.upperBound - start), span.style))
        }
        return inside
    }

    /// A code, raw, HTML, or front matter block's text.
    package static func text(from text: NSAttributedString) -> String {
        native(withoutPlaceholder(text)).string
    }

    /// Code spans that touch (the text between two deleted) as one: written side by side, their backticks would run
    /// together into one fence. Only where the same other styles cover both sides: joined across a link's edge, the
    /// link would have to take in the rest of the code.
    private static func joiningTouchingCode(_ spans: [InlineSpan]) -> [InlineSpan] {
        let code = spans.filter { if case .code = $0.style { true } else { false } }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        guard code.count > 1 else {
            return spans
        }
        let others = spans.filter { if case .code = $0.style { false } else { true } }
        func covering(_ offset: Int) -> Set<InlineSpan> {
            Set(others.filter { $0.range.contains(offset) })
        }
        var joined: [InlineSpan] = []
        for span in code {
            let junction = span.range.lowerBound
            if let last = joined.last, last.range.upperBound == junction, junction > 0, covering(junction - 1) == covering(junction),
               case .code(let left) = last.style, case .code(let right) = span.style {
                joined[joined.count - 1] = InlineSpan(last.range.lowerBound..<span.range.upperBound, .code(backticks: max(left, right)))
            } else {
                joined.append(span)
            }
        }
        return spans.filter { if case .code = $0.style { false } else { true } } + joined
    }

    /// `range` without the characters at `offsets`, as the runs between them.
    private static func pieces(of range: Range<Int>, around offsets: Set<Int>) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var start = range.lowerBound
        for offset in range where offsets.contains(offset) {
            if offset > start {
                pieces.append(start..<offset)
            }
            start = offset + 1
        }
        if range.upperBound > start {
            pieces.append(start..<range.upperBound)
        }
        return pieces
    }

    /// The one character a style stands on, for those that are a single character.
    private static func character(of style: InlineStyle) -> UInt16? {
        switch style {
        case .softBreak:
            0x20
        case .hardBreak:
            0x2028
        case .image, .footnoteReference:
            0xFFFC
        default:
            nil
        }
    }

    /// The text without the placeholder's zero-width space: only that character goes, whatever else its marker covers.
    private static func withoutPlaceholder(_ text: NSAttributedString) -> NSAttributedString {
        let string = text.string as NSString
        var placeholders: [Int] = []
        text.enumerateAttribute(SemanticAttributes.placeholder, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard value != nil else {
                return
            }
            for offset in range.location..<NSMaxRange(range) where string.character(at: offset) == 0x200B {
                placeholders.append(offset)
            }
        }
        guard !placeholders.isEmpty else {
            return text
        }
        let result = NSMutableAttributedString(attributedString: text)
        for offset in placeholders.reversed() {
            result.deleteCharacters(in: NSRange(location: offset, length: 1))
        }
        return result
    }
}

/// Each token's runs joined into one range per contiguous stretch, in order of first appearance: a token split by an
/// edit becomes two pieces, and only an unbroken one can still match its origin.
private nonisolated struct Runs<Token: AnyObject> {
    private(set) var list: [(token: Token, range: Range<Int>)] = []
    /// Each token's latest piece in `list`, so joining a run doesn't search the list.
    private var latest: [ObjectIdentifier: Int] = [:]

    mutating func extend(_ token: Token, _ run: Range<Int>) {
        let key = ObjectIdentifier(token)
        if let index = latest[key], list[index].range.upperBound == run.lowerBound {
            list[index].range = list[index].range.lowerBound..<run.upperBound
        } else {
            latest[key] = list.count
            list.append((token, run))
        }
    }
}
