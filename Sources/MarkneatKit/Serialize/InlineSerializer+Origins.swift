import Foundation

/// Which runs `InlineSerializer` writes as their source, and how it treats the text around them: an origin is copied
/// byte for byte only while its source still reads as the run does where it now stands.
extension InlineSerializer {
    /// `content` with touching runs of one style written in Markdown (the space between `*one* _two_` deleted) as one
    /// span: written apart, their delimiters would run together (`*one**two*`, the `_` taking `*` against a letter) and
    /// read as something else, as two code spans' fences do (`` `one``two` `` is one span holding backticks). Only where
    /// nothing else is written between them (no other span starts or ends there):
    /// after a link's `](…)`, or as HTML tags, they read apart. The origins they held then lie under a larger span, and
    /// aren't used (`usableOrigins`).
    static func joiningTouchingRuns(_ content: InlineContent) -> InlineContent {
        var groups: [Int: [InlineSpan]] = [:]
        var spans: [InlineSpan] = []
        var edges: [Int: Int] = [:]
        for span in content.spans where !span.range.isEmpty {
            edges[span.range.lowerBound, default: 0] += 1
            edges[span.range.upperBound, default: 0] += 1
        }
        for span in content.spans {
            if let kind = joinKind(span.style), !span.range.isEmpty {
                groups[kind, default: []].append(span)
            } else {
                spans.append(span)
            }
        }
        var joined = false
        // The first origin over each range, as a search of them all finds it, made the first time a touching pair asks:
        // searched for each pair, a paragraph of thousands of them took seconds to save.
        var origins: [Range<Int>: InlineOrigin]?
        func originsByRange() -> [Range<Int>: InlineOrigin] {
            if let origins {
                return origins
            }
            let made = Dictionary(content.origins.map { ($0.displayRange, $0) }, uniquingKeysWith: { first, _ in first })
            origins = made
            return made
        }
        // In order of kind: a dictionary's own order changes from one to the next, and spans over the same text keep the
        // order they're added in, which nests their delimiters.
        for (_, group) in groups.sorted(by: { $0.key < $1.key }) {
            var current: InlineSpan?
            for span in group.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
                if let run = current, run.range.upperBound == span.range.lowerBound, edges[span.range.lowerBound] == 2,
                   !readApart(run, span, origins: originsByRange()) {
                    current = InlineSpan(run.range.lowerBound..<span.range.upperBound, run.style)
                    joined = true
                } else {
                    current.map { spans.append($0) }
                    current = span
                }
            }
            current.map { spans.append($0) }
        }
        guard joined else {
            return content
        }
        spans.sort { ($0.range.lowerBound, -$0.range.upperBound) < ($1.range.lowerBound, -$1.range.upperBound) }
        return InlineContent(text: content.text, spans: spans, origins: content.origins)
    }

    /// Whether touching runs `first` and `second` read as they do written as their sources, side by side (`*a*_b_`, as
    /// a file had them): joined, both would be written afresh as one (`*ab*`), however far off the edit was.
    private static func readApart(_ first: InlineSpan, _ second: InlineSpan, origins: [Range<Int>: InlineOrigin]) -> Bool {
        guard let before = origins[first.range], let after = origins[second.range] else {
            return false
        }
        let references = ReferenceTable()
        func read(_ source: String) -> InlineContent {
            InlineParser.parse(Array(source.utf8), references: references)
        }
        return InlineSignature(read(before.source + after.source)) == InlineSignature(read(before.source).appending(read(after.source)))
    }

    /// Which runs read as one style however they're delimited (`*` or `_`, `~` or `~~`, any fence); HTML tags read
    /// apart anyway (`<code>` is `backticks` 0).
    private static func joinKind(_ style: InlineStyle) -> Int? {
        switch style {
        case .strong(let delimiter) where !delimiter.isHTML:
            0
        case .emphasis(let delimiter) where !delimiter.isHTML:
            1
        case .strikethrough(let delimiter) where !delimiter.isHTML:
            2
        case .code(let backticks) where backticks > 0:
            3
        default:
            nil
        }
    }

    /// Origins whose source still describes their display text: no span may cross one's edge or reach past it (a style
    /// typed text took on beyond the run, whose source already closes it, would be written around it a second time),
    /// and on one line (a heading, a table cell) none may bring a line ending, as a paragraph's soft break joined to a
    /// heading would.
    func usableOrigins() -> [InlineOrigin] {
        let units = Array(content.text.utf16)
        let markers = content.spans.filter { if case .footnoteReference = $0.style { true } else { false } }.map(\.range)
        let (markerStarts, markerEnds) = (Set(markers.map(\.lowerBound)), Set(markers.map(\.upperBound)))
        let lineMarkerEnds = Set(markers.filter { startsLine(at: $0.lowerBound, in: units) }.map(\.upperBound))
        return content.origins.filter { origin in
            // Beside a marker, a run whose source would change what the marker reads as is written afresh, escaped.
            if !markers.isEmpty,
               changesMarker(origin, startingAfterOne: markerEnds, startingLines: lineMarkerEnds, endingBeforeOne: markerStarts) {
                return false
            }
            guard context == .paragraph || !origin.source.contains(where: Self.isLineEnding) else {
                return false
            }
            // Breaks written otherwise (a backslash break with only blanks after it, the text cut away by Return, is a
            // `<br>`; a soft break right after a hard one is nothing; so is a `<br>` in a paragraph showing nothing else)
            // aren't written from their source either, which would leave a stray backslash, a blank line, or an HTML
            // block.
            let writesLess = spans.breaks(startingIn: origin.displayRange).contains { span in
                switch span.style {
                case .hardBreak(.backslash):
                    return onlyBlanks(after: span.range.upperBound, in: units)
                case .hardBreak(.html):
                    return onlyBlanks(after: span.range.upperBound, in: units) && showsOnlyBreaks
                case .hardBreak(.spaces):
                    return onlyBlanks(after: span.range.upperBound, in: units) || startsBlankLine(span, in: units)
                case .softBreak:
                    return startsBlankLine(span, in: units)
                default:
                    return false
                }
            }
            guard !writesLess, !endChangesWhatFollows(origin, in: units), !underscoreTouchesAWord(origin, in: units) else {
                return false
            }
            // No span lies across either edge.
            return !origin.displayRange.isEmpty && !spans.crosses(origin.displayRange.lowerBound) && !spans.crosses(origin.displayRange.upperBound)
        }
    }

    /// Whether `origin` stands right beside a footnote's marker, by `markerEnds` and `markerStarts`, as its source would
    /// change what the marker reads as: one starting with `(`, or `[` but for another marker's `[^`, after it makes
    /// the marker a link's text, and `:` after one starting its line (`lineMarkerEnds`) a note's definition; a link
    /// ending in `]` before it (a shortcut link, `[a]`) takes the marker for its label. Mostly text put next to a marker
    /// (a join, a marker typed) stands so; a collapsed or full reference link the file held before one (`[a][][^1]`) is
    /// written afresh all the same. Bracketed text (`[2021][^1]`) and a `:` mid-line keep their source.
    private func changesMarker(
        _ origin: InlineOrigin, startingAfterOne markerEnds: Set<Int>, startingLines lineMarkerEnds: Set<Int>,
        endingBeforeOne markerStarts: Set<Int>
    ) -> Bool {
        let start = origin.displayRange.lowerBound
        if markerEnds.contains(start), let first = origin.source.first {
            if first == "(" || (first == ":" && lineMarkerEnds.contains(start)) || (first == "[" && origin.source.dropFirst().first != "^") {
                return true
            }
        }
        let end = origin.displayRange.upperBound
        return markerStarts.contains(end) && origin.source.last == "]" && spans.ending(at: end).contains { $0.style.isLinkStyle }
    }

    /// Whether `offset` starts a line, past spaces and tabs: the paragraph's start or right after a line ending (a soft
    /// break shows as a space, which the walk stops at).
    private func startsLine(at offset: Int, in text: [UInt16]) -> Bool {
        var offset = offset
        while offset > 0, text[offset - 1] == 0x20 || text[offset - 1] == 0x09, !spans.lineEndingCovers.contains(offset - 1) {
            offset -= 1
        }
        return offset == 0 || spans.lineEndingEnds.contains(offset)
    }

    /// Whether `origin`'s source ends in a way that changes what's written after it, as it can only once the text that
    /// followed it is deleted, retyped, or added:
    /// - an unescaped backslash would escape the next character (a break's backslash, a tag's `<`, a code span's
    ///   backtick);
    /// - spaces the parser trimmed from the paragraph's end (its last run's source keeps them) would show before text
    ///   typed after the run;
    /// - a space before a soft break, past any blanks typed between (which are trimmed there), would end that line in
    ///   two or more spaces, a hard break, since the parser gives a line's trailing spaces to its break.
    ///
    /// Written afresh, the text has its backslashes escaped and those spaces left out.
    private func endChangesWhatFollows(_ origin: InlineOrigin, in units: [UInt16]) -> Bool {
        let end = origin.displayRange.upperBound
        guard end < units.count, end > origin.displayRange.lowerBound else {
            return false
        }
        let backslashes = origin.source.reversed().prefix { $0 == "\\" }.count
        if backslashes % 2 == 1 {
            // Before a letter or digit written as text, it's text too (`$\` then `alpha`); anything else it'd escape.
            let next = Character(Unicode.Scalar(units[end]) ?? " ")
            let plainNext = next.isASCII && (next.isLetter || next.isNumber) && spans.starting(at: end).isEmpty
            if !plainNext {
                return true
            }
        }
        // A `!` it ends with, unescaped, would make a link written right after it an image.
        if origin.source.last == "!", origin.source.dropLast().reversed().prefix(while: { $0 == "\\" }).count % 2 == 0,
           spans.starting(at: end).contains(where: \.style.isLinkStyle) {
            return true
        }
        let endsInBlanks = origin.source.last == " " || origin.source.last == "\t"
        if endsInBlanks, !Self.isBlank(units[end - 1]) {
            return true
        }
        guard context == .paragraph, origin.source.last == " " else {
            return false
        }
        // A soft break shows as a space itself, so it's looked for before each blank is passed over.
        for offset in end..<units.count {
            if spans.starting(at: offset).contains(where: { $0.style == .softBreak }) {
                return true
            }
            guard units[offset] == 0x20 || units[offset] == 0x09, !standsForItself(at: offset) else {
                return false
            }
        }
        return false
    }

    /// Whether `origin` opens or closes with an `_` delimiter (a span starting or ending at its edge) where a letter or
    /// digit now touches it, as once the space beside it is deleted or text is typed against it: within a word, `_`
    /// neither opens nor closes emphasis. Written afresh, the emphasis takes `*`, which does. A run beside it whose
    /// syntax ends or starts there (`*a*_b_`) stands between. An `_` that's text (a formula's subscript, a wiki link's
    /// `_inbox`) stays as written; should it pair with another, saving's next try writes it afresh
    /// (`MarkdownSerializer+Body`).
    private func underscoreTouchesAWord(_ origin: InlineOrigin, in units: [UInt16]) -> Bool {
        let range = origin.displayRange
        let opens = origin.source.hasPrefix("_") && spans.starting(at: range.lowerBound).contains(where: \.style.isEmphasisLike)
        let closes = origin.source.hasSuffix("_") && spans.ending(at: range.upperBound).contains(where: \.style.isEmphasisLike)
        let delimitedBefore = spans.ending(at: range.lowerBound).contains { $0.style.writesSyntax(atEnd: true) }
        let delimitedAfter = spans.starting(at: range.upperBound).contains { $0.style.writesSyntax(atEnd: false) }
        return (opens && !delimitedBefore && Self.isWordCharacter(at: range.lowerBound - 1, in: units))
            || (closes && !delimitedAfter && Self.isWordCharacter(at: range.upperBound, in: units))
    }

    /// For an origin that's a bare URL or address (GFM's extended autolink, not in angle brackets): the link as it holds
    /// anywhere, for where the space before it was deleted, or a tag or link now ends right before it, and GFM would
    /// leave it unlinked (or an address would take in the word before).
    func bareLinkFallback(for origin: InlineOrigin, in units: [UInt16]) -> (fallback: String, kind: BareLink)? {
        // A bare link's source is its text (and, at the paragraph's end, the blanks the parser trimmed): one that isn't
        // (`*<https://x.com>*`, a style around the whole link) isn't one.
        let shown = Self.string(units, origin.displayRange)
        let source = origin.source.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard source == shown, let link = spans.starting(at: origin.displayRange.lowerBound).lazy.compactMap({ span -> LinkSpec? in
            guard span.range == origin.displayRange, case .link(let link) = span.style, link.form == .autolink else {
                return nil
            }
            return link
        }).first else {
            return nil
        }
        let isAddress = link.destination.hasPrefix("mailto:") || link.destination.hasPrefix("xmpp:")
        let kind: BareLink = isAddress ? .address : "http://" + shown == link.destination ? .www : .url
        return (Self.linkHoldingAnywhere(shown, destination: link.destination), kind)
    }

    /// `shown` linked to `destination` in a form that's a link wherever it's written: in angle brackets when it's its own
    /// address, or else as an inline link.
    static func linkHoldingAnywhere(_ shown: String, destination: String) -> String {
        if shown == destination || "mailto:" + shown == destination, !shown.contains(where: { $0 == "<" || $0 == ">" || $0 == " " }) {
            return "<" + shown + ">"
        }
        // A link's text can't hold a bracket the escaper leaves be (a `www.` link takes in a `]`).
        let text = MarkdownEscaper.escapeInline(Substring(shown), before: nil, after: nil, safe: false)
        var bracketed = ""
        var escaped = false
        for character in text {
            if !escaped, character == "[" || character == "]" {
                bracketed.append("\\")
            }
            escaped = !escaped && character == "\\"
            bracketed.append(character)
        }
        return "[" + bracketed + "](" + Self.destination(destination) + ")"
    }

    /// Whether the bare link GFM reads over `linked` of the text ends there as written: only the trailing punctuation it
    /// leaves off one (`?!.,:;*_~)'"`) runs from its end to ASCII whitespace or a line break, a `<` or a tag, or the
    /// text's end, written as it shows (no escape lands in it, no style's delimiter opens in it, no backslash break ends
    /// it), and none of it is punctuation GFM takes in after all (`takesIn`). Anything else would go into the link.
    /// (cmark-gfm ends one at no other blank.) An address ends by its own rules (`endsAddress`).
    func endsBareLink(_ linked: Range<Int>, in text: [UInt16]) -> Bool {
        let isAddress = spans.starting(at: linked.lowerBound).contains { span in
            guard span.range == linked, case .link(let link) = span.style else {
                return false
            }
            return link.destination.hasPrefix("mailto:")
        }
        if isAddress {
            return endsAddress(linked, in: text)
        }
        let trailing = Set("?!.,:;*_~)'\"".utf16)
        let offset = min(linked.upperBound, text.count)
        // A line break shows as a U+2028 (one in the text otherwise is a character like any other).
        func breakStyle(at index: Int) -> InlineStyle? {
            text[index] == 0x2028 ? spans.starting(at: index).first { $0.style.isBreak }?.style : nil
        }
        // A style written with a tag (`<b>`, raw HTML) starting there ends it with the tag's `<`.
        func opensTag(at index: Int) -> Bool {
            spans.starting(at: index).contains { span in
                !span.range.isEmpty && !span.style.isBreak && writtenStart(of: span, in: text).hasPrefix("<")
            }
        }
        var end = offset
        while end < text.count, text[end] != 0x3C, ![0x20, 0x09, 0x0A, 0x0D].contains(text[end]), breakStyle(at: end) == nil,
              !opensTag(at: end) {
            guard trailing.contains(text[end]) else {
                return false
            }
            end += 1
        }
        if end < text.count, breakStyle(at: end) == .hardBreak(.backslash) {
            return false
        }
        // A style starting there writes its delimiter against the link (a code span's backtick, a link's `[`), unless
        // it opens with a tag, whose `<` ends it.
        // (An empty one writes nothing: `trimmed` drops it.)
        let opensStyle = spans.nonEmpty(startingIn: offset..<max(end, offset + 1)).contains { span in
            !span.style.isBreak && !writtenStart(of: span, in: text).hasPrefix("<")
                // Emphasis opening on a blank is written past it (`trimmed`).
                && !(span.style.isEmphasisLike && [0x20, 0x09].contains(text[span.range.lowerBound]))
        }
        let endsAtText = end < text.count && text[end] == 0x3C && !opensTag(at: end)
        let checked = offset..<(endsAtText ? end + 1 : end)
        let shown = Self.string(text, checked)
        let before = offset > 0 ? Self.string(text, (offset - 1)..<offset).last : nil
        let after = checked.upperBound < text.count ? Self.string(text, checked.upperBound..<(checked.upperBound + 1)).first : nil
        guard !opensStyle, MarkdownEscaper.escapeInline(Substring(shown), before: before, after: after, safe: false) == shown else {
            return false
        }
        return !Self.takesIn(text[offset..<end], after: linked, in: text)
    }

    /// Whether GFM takes punctuation it would leave off a link's end, `run`, into the link over `linked` after all: a
    /// `)` closing a `(` of the link's, or a `;` ending an entity name the link ends with (`&b`).
    private static func takesIn(_ run: ArraySlice<UInt16>, after linked: Range<Int>, in text: [UInt16]) -> Bool {
        let link = text[min(linked.lowerBound, run.startIndex)..<run.startIndex]
        if run.contains(0x29), link.count(where: { $0 == 0x28 }) > link.count(where: { $0 == 0x29 }) {
            return true
        }
        guard let semicolon = run.firstIndex(of: 0x3B) else {
            return false
        }
        let name = text[linked.lowerBound..<semicolon].reversed().prefix { isASCIIAlphanumeric($0) }
        return !name.isEmpty && semicolon - name.count - 1 >= linked.lowerBound && text[semicolon - name.count - 1] == 0x26
    }

    /// How `span` starts written: its delimiter, or for a run written whole (code, an image, a footnote's marker, raw
    /// source), its own start.
    private func writtenStart(of span: InlineSpan, in text: [UInt16]) -> String {
        switch span.style {
        case .raw:
            Self.string(text, span.range)
        case .image(let image):
            Self.image(image, safe: safe)
        case .footnoteReference(let label):
            Self.footnoteReference(label)
        case .code:
            "`"
        default:
            opening(span, text: text)
        }
    }

    /// Whether the address GFM reads over `linked` ends there: cmark-gfm finds one in a text run after parsing, and runs
    /// it on over letters and digits, `-`, `_`, `@`, and a `.` before a letter or digit, as the text shows them, until a
    /// style starts.
    private func endsAddress(_ linked: Range<Int>, in text: [UInt16]) -> Bool {
        let end = linked.upperBound
        guard end < text.count, !spans.starting(at: end).contains(where: { !$0.range.isEmpty && !$0.style.isBreak }) else {
            return true
        }
        let unit = text[end]
        if Self.isASCIIAlphanumeric(unit) || [0x2D, 0x5F, 0x40].contains(unit) {
            return false
        }
        return !(unit == 0x2E && end + 1 < text.count && Self.isASCIIAlphanumeric(text[end + 1]))
    }

    private static func isASCIIAlphanumeric(_ unit: UInt16) -> Bool {
        (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
    }

    /// The kinds of bare link GFM finds, which start and end by rules of their own (`autolink.c`).
    enum BareLink {
        case url
        case www
        case address

        /// Whether GFM links one written after `previous` (the last character written, `nil` at the start): a URL after
        /// anything but a letter (which would be read as its scheme's) or a `<`; a `www.` link only after whitespace or one of
        /// `*`, `_`, `~`, and `(`; an address after anything it wouldn't take in as its own (a letter or digit, `.`,
        /// `+`, `-`, `_`, or the `:` of a `mailto:` or `xmpp:`), nor after a `;`, which may end an entity that decodes to
        /// one of those.
        func starts(after previous: Character?) -> Bool {
            guard let previous else {
                return true
            }
            switch self {
            case .url:
                // (Nor after a `<`, which would read as opening it.)
                return !(previous.isASCII && previous.isLetter) && previous != "<"
            case .www:
                return " \t\n\r*_~(".contains(previous)
            case .address:
                return !(previous.isASCII && (previous.isLetter || previous.isNumber)) && !".+-_:;".contains(previous)
            }
        }

        /// Whether one links while a `[` is open: only an address, which GFM finds after parsing.
        var linksInBrackets: Bool {
            self == .address
        }
    }

    /// Whether a span written as syntax of its own covers `offset`: code, an image, a footnote's marker, raw source, or a
    /// link, whose text isn't blank in the file even when it's only spaces.
    private func standsForItself(at offset: Int) -> Bool {
        spans.standsForItself(at: offset)
    }

    static func standsForItself(_ style: InlineStyle) -> Bool {
        switch style {
        case .code, .image, .footnoteReference, .raw, .link:
            true
        default:
            false
        }
    }

    /// Whether nothing but spaces and breaks follows `offset`: no other character, and no code, image, footnote marker,
    /// raw, or link span running past it, which stand for themselves whatever their text.
    func onlyBlanks(after offset: Int, in text: [UInt16]) -> Bool {
        guard !text[min(offset, text.count)...].contains(where: { !Self.isBlank($0) }) else {
            return false
        }
        return !(spans.standingEnd.map { $0 > offset } ?? false)
    }

    /// Whether `span`, a line ending, ends a line holding nothing but spaces and tabs (none under code or another span
    /// written as syntax): one starting at the paragraph's start or right after another line ending (a soft break, a
    /// backslash or spaces break; a `<br>` doesn't end the line in the file). Written, it would make a blank line,
    /// which ends the paragraph.
    func startsBlankLine(_ span: InlineSpan, in text: [UInt16]) -> Bool {
        var offset = span.range.lowerBound
        while offset > 0, text[offset - 1] == 0x20 || text[offset - 1] == 0x09, !spans.lineEndingCovers.contains(offset - 1),
              !standsForItself(at: offset - 1) {
            offset -= 1
        }
        return offset == 0 || spans.lineEndingEnds.contains(offset)
    }

    /// A space, tab, or line break: what a paragraph's end is trimmed of.
    private static func isBlank(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x2028
    }
}

private extension Delimiter {
    var isHTML: Bool {
        if case .html = self {
            return true
        }
        return false
    }
}

private extension InlineStyle {
    var isLinkStyle: Bool {
        if case .link = self {
            return true
        }
        return false
    }

    /// Whether a run of this style is written with syntax of its own at its end (`atEnd`) or start that keeps an `_`
    /// beside it from touching the run's text: a `*` delimiter, a tag, a link's or footnote marker's brackets. An `_`
    /// delimiter runs together with it, and cmark-gfm lets no `_` open or close against a `~`. A bare autolink starts
    /// with its text wherever GFM links one (an `_` before it doesn't stop it), and ends in brackets wherever its text
    /// would run on (`endsBareLink`), as it would into an `_`; raw source is its text.
    func writesSyntax(atEnd: Bool) -> Bool {
        switch self {
        case .strong(let delimiter), .emphasis(let delimiter), .strikethrough(let delimiter):
            delimiter == .asterisk || delimiter.isHTML
        case .underline, .code, .image, .footnoteReference:
            true
        case .link(let link):
            atEnd || link.form != .autolink
        case .softBreak, .hardBreak, .raw:
            false
        }
    }
}
