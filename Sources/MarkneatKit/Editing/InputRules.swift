import Foundation

/// Markdown typed inline that becomes its style as the character closing it is typed: `**bold**`, `*italic*` or
/// `_italic_`, `` `code` ``, `~~strikethrough~~`, `[text](url)`, `![alt](source)`, which becomes the image, and
/// `[^label]` for a note the document defines, which becomes its marker. The delimiters go, and the text between them
/// takes the style, as the paragraph would read once saved and opened again.
///
/// Only plain characters make a rule: a delimiter in code or a bare link's address, written escaped (an origin covers
/// it), or still as the file had it (`untouched`), is text the author meant, and so is one a word or number runs into
/// (`snake_case_name`, `2*3*4`), or one around no letter or digit (`*_*`). Typed inside bold, italic, strikethrough,
/// underline, or a link's text, Markdown nests in it, as `**a *b* c**` reads, when the run holds all of the syntax and
/// isn't the style made (`**` in bold). `_` closes only once the character after it is typed, a space or punctuation:
/// until then, `_load_` could still be `_load_config`.
///
/// Past ASCII, punctuation goes before an opener or after `_` as ASCII's does (`«_q_»`, `「**q**」`), and in scripts
/// written without spaces between words (Chinese, Japanese, Thai) every `*` or `~` delimiter falls between letters,
/// which GFM reads as emphasis (`中*文*`); `_` never opens there.
public enum InputRules {
    /// What a rule makes of a paragraph's content: the content converted, and where the caret goes in it (after the
    /// styled text).
    public struct Match: Sendable, Equatable {
        public let content: InlineContent
        public let caret: Int
        public let style: InlineStyle
    }

    /// The rule the text before `caret` (just after a typed character) completes, if any. `untouched` is text the editor
    /// still shows as it was read from the file, which an origin no longer covers once an edit inside a styled run drops
    /// the run's. `references` are the document's, whose footnotes say which labels a marker can name.
    public static func match(
        _ content: InlineContent,
        caret: Int,
        untouched: [Range<Int>] = [],
        references: ReferenceTable = ReferenceTable()
    ) -> Match? {
        let units = Array(content.text.utf16)
        guard caret > 0, caret <= units.count else {
            return nil
        }
        let scanner = RuleScanner(content: content, units: units, caret: caret, untouched: untouched)
        switch units[caret - 1] {
        case Unit.asterisk, Unit.tilde, Unit.backtick:
            return scanner.delimited(units[caret - 1])
        case Unit.underscore:
            return nil
        case Unit.closeBracket:
            return scanner.footnoteMarker(references: references)
        case Unit.closeParen:
            return scanner.image() ?? scanner.link() ?? closedUnderscore(content, units: units, caret: caret, untouched: untouched)
        default:
            return closedUnderscore(content, units: units, caret: caret, untouched: untouched)
        }
    }

    /// Whether `match` could find a rule at `caret`, by the characters just before it alone: a space, or punctuation
    /// but `)`, closes only `_x_`, so most keys that `mayClose` needn't have a long block read for `match`.
    public static func mayMatch(_ content: InlineContent, caret: Int) -> Bool {
        guard caret > 0, caret <= content.length else {
            return false
        }
        // A pair of units, and the `_` before it.
        let units = content.text.utf16Units(in: max(caret - 3, 0)..<caret)
        switch units[units.count - 1] {
        case Unit.asterisk, Unit.tilde, Unit.backtick, Unit.closeBracket, Unit.closeParen:
            return true
        case Unit.underscore:
            return false
        default:
            return widthClosingUnderscore(units, caret: units.count) != nil
        }
    }

    /// Whether `text`, typed, can close a rule: a delimiter, or punctuation or a space, which closes `_x_` before it.
    public static func mayClose(_ text: String) -> Bool {
        let units = Array(text.utf16)
        guard text.count == 1, let last = units.last else {
            return false
        }
        return [Unit.asterisk, Unit.tilde, Unit.backtick, Unit.closeParen, Unit.closeBracket].contains(last)
            || Unit.endsUnderscore(Unit.scalar(endingAt: units.count, in: units))
    }

    /// `_x_` or `__x__` closed by the space or punctuation just typed after it, which stays after the styled text.
    private static func closedUnderscore(_ content: InlineContent, units: [UInt16], caret: Int, untouched: [Range<Int>]) -> Match? {
        guard let width = widthClosingUnderscore(units, caret: caret) else {
            return nil
        }
        let scanner = RuleScanner(content: content, units: units, caret: caret - width, untouched: untouched)
        return scanner.delimited(Unit.underscore).map { Match(content: $0.content, caret: $0.caret + width, style: $0.style) }
    }

    /// How many units the character before `caret` takes, a pair past the Basic Multilingual Plane, where it's a space or
    /// punctuation right after a `_`.
    private static func widthClosingUnderscore(_ units: [UInt16], caret: Int) -> Int? {
        let typed = Unit.scalar(endingAt: caret, in: units)
        let width = typed.utf16.count
        guard caret > width, units[caret - width - 1] == Unit.underscore, Unit.endsUnderscore(typed) else {
            return nil
        }
        return width
    }
}

/// The units the rules read, and what the characters around a delimiter allow.
private enum Unit {
    static let asterisk: UInt16 = 0x2A
    static let underscore: UInt16 = 0x5F
    static let tilde: UInt16 = 0x7E
    static let backtick: UInt16 = 0x60
    static let openBracket: UInt16 = 0x5B
    static let closeBracket: UInt16 = 0x5D
    static let openParen: UInt16 = 0x28
    static let closeParen: UInt16 = 0x29
    static let openAngle: UInt16 = 0x3C
    static let closeAngle: UInt16 = 0x3E
    static let bang: UInt16 = 0x21
    static let caret: UInt16 = 0x5E
    static let backslash: UInt16 = 0x5C
    static let hardBreak: UInt16 = 0x2028

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0xA0 || unit == hardBreak
    }

    /// A space, or one past ASCII (the ideographic space).
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value <= 0xFFFF && isSpace(UInt16(scalar.value)) || scalar.properties.generalCategory == .spaceSeparator
    }

    /// The character starting at `start`, a surrogate pair read as one.
    static func scalar(startingAt start: Int, in units: [UInt16]) -> Unicode.Scalar {
        let first = units[start]
        if UTF16.isLeadSurrogate(first), start + 1 < units.count, UTF16.isTrailSurrogate(units[start + 1]) {
            return UTF16.decode(UTF16.EncodedScalar([first, units[start + 1]]))
        }
        return Unicode.Scalar(first) ?? "\u{FFFD}"
    }

    /// The character whose last unit is just before `end`, a surrogate pair read as one.
    static func scalar(endingAt end: Int, in units: [UInt16]) -> Unicode.Scalar {
        let last = units[end - 1]
        if UTF16.isTrailSurrogate(last), end >= 2, UTF16.isLeadSurrogate(units[end - 2]) {
            return UTF16.decode(UTF16.EncodedScalar([units[end - 2], last]))
        }
        return Unicode.Scalar(last) ?? "\u{FFFD}"
    }

    /// A letter or digit, in any script.
    static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    /// Punctuation past ASCII, which Markdown reads around a delimiter as it does ASCII's.
    static func isUnicodePunctuation(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.value >= 0x80 else {
            return false
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation:
            return true
        default:
            return false
        }
    }

    /// A letter of a script written without spaces between words: Han (with its marks, `々`), kana, Thai, Lao, Myanmar,
    /// Khmer.
    static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3005...0x3007, 0x3021...0x3029, 0x3038...0x303B, 0x3040...0x30FF,
             0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x323AF:
            scalar.properties.isAlphabetic
        default:
            false
        }
    }

    /// What an opening delimiter may follow: nothing (the line's start), a space, an opening bracket or quote, or
    /// punctuation past ASCII; and `*` or `~`, a letter of a script written without spaces.
    static func opensAfter(_ scalar: Unicode.Scalar, delimiter: UInt16) -> Bool {
        if scalar.value < 0x80 {
            return isSpace(scalar) || [0x28, 0x5B, 0x7B, 0x22, 0x27].contains(scalar.value)
        }
        return isSpace(scalar) || isUnicodePunctuation(scalar) || delimiter != underscore && isUnspaced(scalar)
    }

    /// What, typed after a `_`, ends it: a space or punctuation, never a letter or digit (`_load_config`).
    static func endsUnderscore(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 0x80 {
            return isSpace(scalar) || [0x2E, 0x2C, 0x21, 0x3F, 0x3B, 0x3A, 0x29, 0x22, 0x27].contains(scalar.value)
        }
        return isSpace(scalar) || isUnicodePunctuation(scalar)
    }
}

private struct RuleScanner {
    let content: InlineContent
    let units: [UInt16]
    let caret: Int
    let untouched: [Range<Int>]

    /// `*x*`, `**x**`, `_x_`, `__x__`, `~~x~~`, or `` `x` `` closed by the run of `delimiter` ending at the caret.
    func delimited(_ delimiter: UInt16) -> InputRules.Match? {
        // The run just typed, which nothing after the caret continues: `**` is still being typed as `*`.
        let close = runStart(of: delimiter, endingAt: caret)..<caret
        guard caret == units.count || units[caret] != delimiter, let style = style(for: delimiter, count: close.count) else {
            return nil
        }
        guard let open = opening(delimiter, count: close.count, before: close.lowerBound), open.upperBound < close.lowerBound else {
            return nil
        }
        let inner = open.upperBound..<close.lowerBound
        guard isTyped([open, close], making: style, over: open.lowerBound..<close.upperBound),
              fits(delimiter, inner: inner, open: open, close: close) else {
            return nil
        }
        return converting(open: open, close: close, inner: inner, to: style)
    }

    /// `![alt](source)` closed by the `)` just typed: the syntax becomes the image's one character. The alternative text
    /// may be empty, as it often is.
    func image() -> InputRules.Match? {
        guard let (bracketClose, destination) = destinationJustClosed() else {
            return nil
        }
        guard let bracketOpen = units[..<bracketClose].lastIndex(of: Unit.openBracket), bracketOpen > 0,
              units[bracketOpen - 1] == Unit.bang, !units[(bracketOpen + 1)..<bracketClose].contains(Unit.closeBracket) else {
            return nil
        }
        let syntax = (bracketOpen - 1)..<caret
        guard let source = address(in: destination, over: syntax) else {
            return nil
        }
        let spec = ImageSpec(source: source, alt: String(decoding: units[(bracketOpen + 1)..<bracketClose], as: UTF16.self))
        let delimiters = [syntax.lowerBound..<destination.lowerBound, destination.upperBound..<caret]
        guard isTyped(delimiters, making: .image(spec), over: syntax), !hasHardBreak(in: syntax) else {
            return nil
        }
        // In the runs the syntax was typed in, which go on through it, but not in the link a pasted address is.
        let runs = content.spans.filter { $0.range.lowerBound <= syntax.lowerBound && syntax.upperBound <= $0.range.upperBound }
            .map { InlineSpan(0..<1, $0.style) }
        let image = InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, .image(spec))] + runs)
        let converted = content.slice(0..<syntax.lowerBound).appending(image).appending(content.slice(syntax.upperBound..<units.count))
        return InputRules.Match(content: converted, caret: syntax.lowerBound + 1, style: .image(spec))
    }

    /// `[^label]` closed by the `]` just typed, for a note `references` define, as the file would read it: the syntax
    /// becomes the marker's one character.
    func footnoteMarker(references: ReferenceTable) -> InputRules.Match? {
        guard !references.footnotes.isEmpty, let open = units[..<(caret - 1)].lastIndex(of: Unit.openBracket), open + 3 < caret,
              units[open + 1] == Unit.caret else {
            return nil
        }
        let labelRange = (open + 2)..<(caret - 1)
        let label = String(decoding: units[labelRange], as: UTF16.self)
        let syntax = open..<caret
        let marker = InlineStyle.footnoteReference(label: label)
        guard !units[labelRange].contains(where: InlineContent.endsFootnoteLabel),
              InlineContent.showsMarker(label, in: references), isTyped([syntax], making: marker, over: syntax) else {
            return nil
        }
        // In the runs the syntax was typed in, which go on through it.
        let runs = content.spans.filter { $0.range.overlaps(syntax) }.map { InlineSpan(0..<1, $0.style) }
        let piece = InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, marker)] + runs)
        let converted = content.slice(0..<open).appending(piece).appending(content.slice(caret..<units.count))
        return InputRules.Match(content: converted, caret: open + 1, style: marker)
    }

    /// `[text](url)` closed by the `)` just typed, not an image's `![…](…)`.
    func link() -> InputRules.Match? {
        guard let (bracketClose, destination) = destinationJustClosed() else {
            return nil
        }
        guard let bracketOpen = units[..<bracketClose].lastIndex(of: Unit.openBracket), bracketOpen < bracketClose - 1,
              !units[(bracketOpen + 1)..<bracketClose].contains(Unit.closeBracket),
              bracketOpen == 0 || units[bracketOpen - 1] != Unit.bang,
              let address = address(in: destination, over: bracketOpen..<caret) else {
            return nil
        }
        let text = (bracketOpen + 1)..<bracketClose
        let link = InlineStyle.link(LinkSpec(destination: address))
        // A link in a link wouldn't read back.
        let holdsLink = content.spans.contains { $0.style.isLink && $0.range.overlaps(text) }
        let delimiters = [bracketOpen..<text.lowerBound, bracketClose..<destination.lowerBound, destination.upperBound..<caret]
        guard isTyped(delimiters, making: link, over: bracketOpen..<caret), !hasHardBreak(in: bracketOpen..<caret), !holdsLink else {
            return nil
        }
        return converting(open: bracketOpen..<text.lowerBound, close: bracketClose..<caret, inner: text, to: link)
    }

    /// The `]` before the `(` that the `)` just typed closes, past the pairs of parentheses between, and the address there,
    /// without the `<` and `>` it may be written in.
    private func destinationJustClosed() -> (bracketClose: Int, address: Range<Int>)? {
        let end = caret - 1
        var (start, depth) = (end, 0)
        while start > 0, !Unit.isSpace(units[start - 1]), depth + nesting(at: start - 1) >= 0 {
            start -= 1
            depth += nesting(at: start)
        }
        guard start > 1, units[start - 1] == Unit.openParen, units[start - 2] == Unit.closeBracket, nesting(at: end) > 0,
              !isInCode(at: start - 2) else {
            return nil
        }
        guard units[start] == Unit.openAngle else {
            return start == end ? nil : (start - 2, start..<end)
        }
        return start + 2 < end && units[end - 1] == Unit.closeAngle ? (start - 2, (start + 1)..<(end - 1)) : nil
    }

    /// Whether `index` is in code still being typed (`InputRules.openCode(in:)`), which a link in it would keep from closing.
    private func isInCode(at index: Int) -> Bool {
        let code = content.spans.filter { $0.style.isKind(of: .code(backticks: 1)) }.map(\.range)
        let open = InputRules.openCode(in: units[..<index], leavingOut: untouched + content.origins.map(\.displayRange) + code)
        return open.map { isTyped([$0], making: .code(backticks: $0.count), over: $0.lowerBound..<caret) } ?? false
    }

    /// 1 for a `)` at `index`, -1 for a `(`, and 0 for anything else, as one after a backslash is.
    private func nesting(at index: Int) -> Int {
        guard [Unit.openParen, Unit.closeParen].contains(units[index]) else {
            return 0
        }
        let isEscaped = (index - runStart(of: Unit.backslash, endingAt: index)) % 2 == 1
        return isEscaped ? 0 : units[index] == Unit.closeParen ? 1 : -1
    }

    /// Where the text at `range` leads: as itself, its backslash escapes read, or, pasted as a link showing its address
    /// (`www.x.example`), with the scheme that link adds, however its text was edited since. `nil` when it has another style,
    /// but for one over all of `extent`, or a link that shows something else, or its address as a page shortened it or
    /// broke it up with invisible characters.
    private func address(in range: Range<Int>, over extent: Range<Int>) -> String? {
        let text = String(decoding: units[range], as: UTF16.self)
        let spans = content.spans.filter { span in
            span.range.overlaps(range) && !(span.range.lowerBound <= extent.lowerBound && extent.upperBound <= span.range.upperBound)
        }
        guard !spans.isEmpty else {
            return MarkdownReferences.unescaped(text)
        }
        var scheme: String?
        var showsAddress = true
        for span in spans {
            guard case .link(let link) = span.style, link.title?.isEmpty != false,
                  range.lowerBound <= span.range.lowerBound, span.range.upperBound <= range.upperBound else {
                return nil
            }
            let shown = String(decoding: units[span.range], as: UTF16.self)
            guard link.destination.contains(shown) || !Self.isAltered(shown) else {
                return nil
            }
            // Cut short, one with a scheme is still an address, but `README` only names `README.md`.
            let isShown = link.destination == shown || shown.contains(":") && link.destination.hasPrefix(shown)
            showsAddress = showsAddress && (link.form == .autolink || isShown)
            scheme = scheme ?? link.scheme(addedTo: text)
        }
        return scheme.map { $0 + text } ?? InlineContent.ownAddress(text) ?? (showsAddress ? text : nil)
    }

    private static func isAltered(_ shown: String) -> Bool {
        shown.contains("…") || shown.contains("...") || shown.unicodeScalars.contains { $0.properties.generalCategory == .format }
    }

    private func style(for delimiter: UInt16, count: Int) -> InlineStyle? {
        switch (delimiter, count) {
        case (Unit.asterisk, 1):
            .emphasis(.asterisk)
        case (Unit.asterisk, 2):
            .strong(.asterisk)
        case (Unit.underscore, 1):
            .emphasis(.underscore)
        case (Unit.underscore, 2):
            .strong(.underscore)
        case (Unit.tilde, 2):
            .strikethrough(.tilde(count: 2))
        case (Unit.backtick, 1...3):
            .code(backticks: count)
        default:
            nil
        }
    }

    /// The nearest run of exactly `count` `delimiter`s before `end` on the same line.
    private func opening(_ delimiter: UInt16, count: Int, before end: Int) -> Range<Int>? {
        var position = end - 1
        while position >= 0, units[position] != Unit.hardBreak {
            if units[position] == delimiter {
                let start = runStart(of: delimiter, endingAt: position + 1)
                if position + 1 - start == count {
                    return start..<(position + 1)
                }
                // Code runs past other runs of backticks; any other delimiter's run of another length isn't this one's.
                if delimiter != Unit.backtick {
                    return nil
                }
                position = start - 1
                continue
            }
            position -= 1
        }
        return nil
    }

    /// Whether the text between the delimiters reads as the style: not empty, and for all but code, starting and ending
    /// with text that holds a letter or digit, the opener not run into by a word before it (`opensAfter`).
    private func fits(_ delimiter: UInt16, inner: Range<Int>, open: Range<Int>, close: Range<Int>) -> Bool {
        guard !inner.isEmpty, !hasHardBreak(in: inner) else {
            return false
        }
        if delimiter == Unit.backtick {
            // Code shows its text literally: nothing in it may already be styled, but for the runs it was typed in.
            return !content.spans.contains { span in
                span.range.overlaps(inner) && !(span.range.lowerBound <= open.lowerBound && close.upperBound <= span.range.upperBound)
            }
        }
        let first = Unit.scalar(startingAt: inner.lowerBound, in: units)
        guard !Unit.isSpace(first), !Unit.isSpace(Unit.scalar(endingAt: inner.upperBound, in: units)),
              String(decoding: units[inner], as: UTF16.self).unicodeScalars.contains(where: Unit.isLetterOrDigit) else {
            return false
        }
        guard open.lowerBound > 0 else {
            return true
        }
        let before = Unit.scalar(endingAt: open.lowerBound, in: units)
        // Between letters, the opener reads as one only before more text: before punctuation it would need a space or
        // punctuation ahead of it.
        return Unit.opensAfter(before, delimiter: delimiter) && (!Unit.isUnspaced(before) || Unit.isLetterOrDigit(first))
    }

    private func runStart(of delimiter: UInt16, endingAt end: Int) -> Int {
        var start = end
        while start > 0, units[start - 1] == delimiter {
            start -= 1
        }
        return start
    }

    /// Whether the syntax at `delimiters` was typed as it is, to make `style` over `extent` (the syntax and what it
    /// styles): no origin covers it (it wasn't written escaped), it isn't as the file had it, and any span over it is a
    /// run the new style nests in.
    private func isTyped(_ delimiters: [Range<Int>], making style: InlineStyle, over extent: Range<Int>) -> Bool {
        !delimiters.contains { range in
            content.origins.contains { $0.displayRange.overlaps(range) } || untouched.contains { $0.overlaps(range) }
                || content.spans.contains { $0.range.overlaps(range) && !nests(style, in: $0, over: extent) }
        }
    }

    /// Whether `style`, made over `extent`, goes inside `span`: bold, italic, strikethrough, underline, or a link's text
    /// (not a bare link's address) holding all of `extent`, and not the style itself (`**` typed in bold).
    private func nests(_ style: InlineStyle, in span: InlineSpan, over extent: Range<Int>) -> Bool {
        guard span.range.lowerBound <= extent.lowerBound, extent.upperBound <= span.range.upperBound, !span.style.isKind(of: style) else {
            return false
        }
        switch span.style {
        case .strong, .emphasis, .strikethrough, .underline:
            return true
        case .link(let link):
            return link.form != .autolink
        case .code(let backticks):
            // HTML's `<code>` holds Markdown, a marker in it read as one (`InlineSerializer.htmlCode`).
            guard case .footnoteReference = style else {
                return false
            }
            return backticks == 0
        case .image, .footnoteReference, .softBreak, .hardBreak, .raw:
            return false
        }
    }

    private func hasHardBreak(in range: Range<Int>) -> Bool {
        units[range].contains(Unit.hardBreak)
    }

    /// The content without `open` and `close`, `inner` taking `style`. A run it was typed in goes on through it, its
    /// pieces joining again (`appending`).
    private func converting(open: Range<Int>, close: Range<Int>, inner: Range<Int>, to style: InlineStyle) -> InputRules.Match {
        let before = content.slice(0..<open.lowerBound)
        var middle = content.slice(inner)
        let after = content.slice(close.upperBound..<units.count)
        middle.spans.append(InlineSpan(0..<middle.length, style))
        middle.spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        middle.origins = []
        let converted = before.appending(middle).appending(after)
        return InputRules.Match(content: converted, caret: open.lowerBound + inner.count, style: style)
    }
}

private extension InlineStyle {
    /// Whether this is the same kind of style as `other`, however each is written.
    func isKind(of other: InlineStyle) -> Bool {
        switch (self, other) {
        case (.strong, .strong), (.emphasis, .emphasis), (.strikethrough, .strikethrough), (.code, .code), (.underline, .underline),
             (.link, .link), (.image, .image), (.footnoteReference, .footnoteReference), (.softBreak, .softBreak), (.hardBreak, .hardBreak),
             (.raw, .raw):
            true
        default:
            false
        }
    }
}
