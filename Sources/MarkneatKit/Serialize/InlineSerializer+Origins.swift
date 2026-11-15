import Foundation

/// Which runs `InlineSerializer` writes as their source, and how it treats the text around them: an origin is copied
/// byte for byte only while its source still reads as the run does where it now stands.
extension InlineSerializer {
    /// `content` with touching runs of one style written in Markdown (the space between `*one* _two_` deleted) as one
    /// span: written apart, their delimiters would run together (`*one**two*`, the `_` taking `*` against a letter) and
    /// read as something else. Only where nothing else is written between them (no other span starts or ends there):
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
        for group in groups.values {
            var current: InlineSpan?
            for span in group.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
                if let run = current, run.range.upperBound == span.range.lowerBound, edges[span.range.lowerBound] == 2 {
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

    /// Which runs read as one style however they're delimited (`*` or `_`, `~` or `~~`); HTML tags read apart anyway.
    private static func joinKind(_ style: InlineStyle) -> Int? {
        switch style {
        case .strong(let delimiter) where !delimiter.isHTML:
            0
        case .emphasis(let delimiter) where !delimiter.isHTML:
            1
        case .strikethrough(let delimiter) where !delimiter.isHTML:
            2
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
        return content.origins.filter { origin in
            guard context == .paragraph || !origin.source.contains(where: Self.isLineEnding) else {
                return false
            }
            // Breaks written otherwise (a backslash break with only blanks after it, the text cut away by Return, is a
            // `<br>`; a soft break right after a hard one is nothing; so is a `<br>` in a paragraph showing nothing else)
            // aren't written from their source either, which would leave a stray backslash, a blank line, or an HTML
            // block.
            let writesLess = content.spans.contains { span in
                guard origin.displayRange.contains(span.range.lowerBound) else {
                    return false
                }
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
            return !origin.displayRange.isEmpty && content.spans.allSatisfy { span in
                !span.range.overlaps(origin.displayRange) || origin.displayRange.contains(span.range)
            }
        }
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
            let plainNext = next.isASCII && (next.isLetter || next.isNumber) && !content.spans.contains { $0.range.lowerBound == end }
            if !plainNext {
                return true
            }
        }
        // A `!` it ends with, unescaped, would make a link written right after it an image.
        if origin.source.last == "!", origin.source.dropLast().reversed().prefix(while: { $0 == "\\" }).count % 2 == 0,
           content.spans.contains(where: { $0.range.lowerBound == end && $0.style.isLinkStyle }) {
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
            if content.spans.contains(where: { $0.range.lowerBound == offset && $0.style == .softBreak }) {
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
    /// neither opens nor closes emphasis. Written afresh, the emphasis takes `*`, which does. An `_` that's text (a
    /// formula's subscript, a wiki link's `_inbox`) stays as written; should it pair with another, saving's next try
    /// writes it afresh (`MarkdownSerializer+Body`).
    private func underscoreTouchesAWord(_ origin: InlineOrigin, in units: [UInt16]) -> Bool {
        let range = origin.displayRange
        let opens = origin.source.hasPrefix("_") && content.spans.contains { $0.range.lowerBound == range.lowerBound && $0.style.isEmphasisLike }
        let closes = origin.source.hasSuffix("_") && content.spans.contains { $0.range.upperBound == range.upperBound && $0.style.isEmphasisLike }
        return (opens && Self.isWordCharacter(at: range.lowerBound - 1, in: units))
            || (closes && Self.isWordCharacter(at: range.upperBound, in: units))
    }

    /// For an origin that's a bare URL or address (GFM's extended autolink, not in angle brackets): the link as it holds
    /// anywhere, for where the space before it was deleted, or a tag or link now ends right before it, and GFM would
    /// leave it unlinked (or an address would take in the word before).
    func bareLinkFallback(for origin: InlineOrigin, in units: [UInt16]) -> String? {
        guard !origin.source.hasPrefix("<"), let link = content.spans.lazy.compactMap({ span -> LinkSpec? in
            guard span.range == origin.displayRange, case .link(let link) = span.style, link.form == .autolink else {
                return nil
            }
            return link
        }).first else {
            return nil
        }
        return Self.linkHoldingAnywhere(Self.string(units, origin.displayRange), destination: link.destination)
    }

    /// `shown` linked to `destination` in a form that's a link wherever it's written: in angle brackets when it's its own
    /// address, or else as an inline link.
    static func linkHoldingAnywhere(_ shown: String, destination: String) -> String {
        if shown == destination || "mailto:" + shown == destination, !shown.contains(where: { $0 == "<" || $0 == ">" || $0 == " " }) {
            return "<" + shown + ">"
        }
        return "[" + MarkdownEscaper.escapeInline(Substring(shown), before: nil, after: nil, safe: false) + "](" + Self.destination(destination) + ")"
    }

    /// Whether a bare link GFM reads ends at `offset` of the text: only the trailing punctuation it leaves out of one
    /// (`?!.,:;*_~)'"`) runs from there to whitespace, a `<`, or the text's end. Anything else would go into the link,
    /// a backslash break's `\` too (`writesBackslash`, asked only of whitespace, which a break shows as).
    static func endsBareLink(at offset: Int, in text: [UInt16], writesBackslash: (Int) -> Bool = { _ in false }) -> Bool {
        let trailing = Set("?!.,:;*_~)'\"".utf16)
        for index in min(offset, text.count)..<text.count {
            let unit = text[index]
            if unit == 0x3C {
                return true
            }
            if Unicode.Scalar(unit)?.properties.isWhitespace ?? false {
                return !writesBackslash(index)
            }
            guard trailing.contains(unit) else {
                return false
            }
        }
        return true
    }

    /// Whether GFM links a bare URL written after `previous` (the last character written, `nil` at the start): only
    /// after whitespace or one of `*`, `_`, `~`, and `(`.
    static func startsBareLink(after previous: Character?) -> Bool {
        guard let previous else {
            return true
        }
        return " \t\n\r*_~(".contains(previous)
    }

    /// Whether a span written as syntax of its own covers `offset`: code, an image, raw source, or a link, whose text
    /// isn't blank in the file even when it's only spaces.
    private func standsForItself(at offset: Int) -> Bool {
        content.spans.contains { $0.range.contains(offset) && Self.standsForItself($0.style) }
    }

    private static func standsForItself(_ style: InlineStyle) -> Bool {
        switch style {
        case .code, .image, .raw, .link:
            true
        default:
            false
        }
    }

    /// Whether nothing but spaces and breaks follows `offset`: no other character, and no code, image, raw, or link
    /// span running past it, which stand for themselves whatever their text.
    func onlyBlanks(after offset: Int, in text: [UInt16]) -> Bool {
        guard !text[min(offset, text.count)...].contains(where: { !Self.isBlank($0) }) else {
            return false
        }
        return !content.spans.contains { $0.range.upperBound > offset && Self.standsForItself($0.style) }
    }

    /// Whether `span`, a line ending, ends a line holding nothing but spaces and tabs (none under code or another span
    /// written as syntax): one starting at the paragraph's start or right after another line ending (a soft break, a
    /// backslash or spaces break; a `<br>` doesn't end the line in the file). Written, it would make a blank line,
    /// which ends the paragraph.
    func startsBlankLine(_ span: InlineSpan, in text: [UInt16]) -> Bool {
        let endings = content.spans.filter { other in
            switch other.style {
            case .softBreak, .hardBreak(.backslash), .hardBreak(.spaces):
                return true
            default:
                return false
            }
        }
        var offset = span.range.lowerBound
        while offset > 0, text[offset - 1] == 0x20 || text[offset - 1] == 0x09, !endings.contains(where: { $0.range.contains(offset - 1) }),
              !standsForItself(at: offset - 1) {
            offset -= 1
        }
        return offset == 0 || endings.contains { $0.range.upperBound == offset }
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
}
