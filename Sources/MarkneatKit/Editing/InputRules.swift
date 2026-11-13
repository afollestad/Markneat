import Foundation

/// Markdown typed inline that becomes its style as the character closing it is typed: `**bold**`, `*italic*` or
/// `_italic_`, `` `code` ``, `~~strikethrough~~`, `[text](url)`, and `![alt](source)`, which becomes the image. The
/// delimiters go, and the text between them takes the style, as the paragraph would read once saved and opened again.
///
/// Only plain characters make a rule: a delimiter inside a span (code, a link) or written escaped (an origin covers it)
/// is text the author meant, and so is one a word or number runs into (`snake_case_name`, `2*3*4`), or one around no
/// letter or digit (`*_*`). `_` closes only once the character after it is typed, a space or punctuation: until then,
/// `_load_` could still be `_load_config`.
public enum InputRules {
    /// What a rule makes of a paragraph's content: the content converted, and where the caret goes in it (after the
    /// styled text).
    public struct Match: Sendable, Equatable {
        public let content: InlineContent
        public let caret: Int
        public let style: InlineStyle
    }

    /// The rule the text before `caret` (just after a typed character) completes, if any.
    public static func match(_ content: InlineContent, caret: Int) -> Match? {
        let units = Array(content.text.utf16)
        guard caret > 0, caret <= units.count else {
            return nil
        }
        let scanner = RuleScanner(content: content, units: units, caret: caret)
        switch units[caret - 1] {
        case Unit.asterisk, Unit.tilde, Unit.backtick:
            return scanner.delimited(units[caret - 1])
        case Unit.underscore:
            return nil
        case Unit.closeParen:
            return scanner.image() ?? scanner.link() ?? closedUnderscore(content, units: units, caret: caret)
        default:
            return closedUnderscore(content, units: units, caret: caret)
        }
    }

    /// `_x_` or `__x__` closed by the space or punctuation just typed after it, which stays after the styled text.
    private static func closedUnderscore(_ content: InlineContent, units: [UInt16], caret: Int) -> Match? {
        guard caret >= 2, units[caret - 2] == Unit.underscore, Unit.endsUnderscore(units[caret - 1]) else {
            return nil
        }
        let scanner = RuleScanner(content: content, units: units, caret: caret - 1)
        return scanner.delimited(Unit.underscore).map { Match(content: $0.content, caret: $0.caret + 1, style: $0.style) }
    }
}

/// The ASCII units the rules read.
private enum Unit {
    static let asterisk: UInt16 = 0x2A
    static let underscore: UInt16 = 0x5F
    static let tilde: UInt16 = 0x7E
    static let backtick: UInt16 = 0x60
    static let openBracket: UInt16 = 0x5B
    static let closeBracket: UInt16 = 0x5D
    static let openParen: UInt16 = 0x28
    static let closeParen: UInt16 = 0x29
    static let bang: UInt16 = 0x21
    static let hardBreak: UInt16 = 0x2028

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0xA0 || unit == hardBreak
    }

    static func isWordCharacter(_ unit: UInt16) -> Bool {
        isAlphanumeric(unit) || unit >= 0x80 && !isSpace(unit)
    }

    static func isAlphanumeric(_ unit: UInt16) -> Bool {
        (0x30...0x39).contains(unit) || (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
    }

    /// What an opening delimiter may follow: nothing (the line's start), a space, or an opening bracket or quote.
    static func opensAfter(_ unit: UInt16) -> Bool {
        isSpace(unit) || [0x28, 0x5B, 0x7B, 0x22, 0x27, 0x201C, 0x2018].contains(unit)
    }

    /// What, typed after a `_`, ends it: a space or punctuation, never a letter or digit (`_load_config`).
    static func endsUnderscore(_ unit: UInt16) -> Bool {
        isSpace(unit) || [0x2E, 0x2C, 0x21, 0x3F, 0x3B, 0x3A, 0x29, 0x22, 0x27, 0x201D, 0x2019].contains(unit)
    }
}

private struct RuleScanner {
    let content: InlineContent
    let units: [UInt16]
    let caret: Int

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
        guard isPlain(open), isPlain(close), fits(delimiter, inner: inner, open: open, close: close) else {
            return nil
        }
        return converting(open: open, close: close, inner: inner, to: style)
    }

    /// `![alt](source)` closed by the `)` just typed: the syntax becomes the image's one character. The alternative text
    /// may be empty, as it often is.
    func image() -> InputRules.Match? {
        let close = (caret - 1)..<caret
        guard let parenOpen = units[..<close.lowerBound].lastIndex(of: Unit.openParen), parenOpen > 1,
              units[parenOpen - 1] == Unit.closeBracket else {
            return nil
        }
        let destination = (parenOpen + 1)..<close.lowerBound
        guard !destination.isEmpty, !units[destination].contains(where: { Unit.isSpace($0) || $0 == Unit.closeParen }) else {
            return nil
        }
        let bracketClose = parenOpen - 1
        guard let bracketOpen = units[..<bracketClose].lastIndex(of: Unit.openBracket), bracketOpen > 0,
              units[bracketOpen - 1] == Unit.bang, !units[(bracketOpen + 1)..<bracketClose].contains(Unit.closeBracket) else {
            return nil
        }
        let syntax = (bracketOpen - 1)..<caret
        guard isPlain(syntax), !hasHardBreak(in: syntax) else {
            return nil
        }
        let spec = ImageSpec(
            source: String(decoding: units[destination], as: UTF16.self),
            alt: String(decoding: units[(bracketOpen + 1)..<bracketClose], as: UTF16.self)
        )
        let image = InlineContent(text: "\u{FFFC}", spans: [InlineSpan(0..<1, .image(spec))])
        let converted = content.slice(0..<syntax.lowerBound).appending(image).appending(content.slice(syntax.upperBound..<units.count))
        return InputRules.Match(content: converted, caret: syntax.lowerBound + 1, style: .image(spec))
    }

    /// `[text](url)` closed by the `)` just typed, not an image's `![…](…)`.
    func link() -> InputRules.Match? {
        let close = (caret - 1)..<caret
        guard let parenOpen = units[..<close.lowerBound].lastIndex(of: Unit.openParen), parenOpen > 0,
              units[parenOpen - 1] == Unit.closeBracket else {
            return nil
        }
        let destination = (parenOpen + 1)..<close.lowerBound
        guard !destination.isEmpty, !units[destination].contains(where: { Unit.isSpace($0) || $0 == Unit.closeParen }) else {
            return nil
        }
        let bracketClose = parenOpen - 1
        guard let bracketOpen = units[..<bracketClose].lastIndex(of: Unit.openBracket), bracketOpen < bracketClose - 1,
              !units[(bracketOpen + 1)..<bracketClose].contains(Unit.closeBracket),
              bracketOpen == 0 || units[bracketOpen - 1] != Unit.bang else {
            return nil
        }
        let text = (bracketOpen + 1)..<bracketClose
        let syntax = [bracketOpen..<text.lowerBound, bracketClose..<caret]
        // A link in a link wouldn't read back.
        let holdsLink = content.spans.contains { $0.style.isLink && $0.range.overlaps(text) }
        guard syntax.allSatisfy(isPlain), !hasHardBreak(in: bracketOpen..<caret), !holdsLink else {
            return nil
        }
        let url = String(decoding: units[destination], as: UTF16.self)
        return converting(open: bracketOpen..<text.lowerBound, close: bracketClose..<caret, inner: text, to: .link(LinkSpec(destination: url)))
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
    /// with text, the opener not run into by a word before it when it's `_`.
    private func fits(_ delimiter: UInt16, inner: Range<Int>, open: Range<Int>, close: Range<Int>) -> Bool {
        guard !inner.isEmpty, !hasHardBreak(in: inner) else {
            return false
        }
        if delimiter == Unit.backtick {
            // Code shows its text literally: nothing in it may already be styled.
            return !content.spans.contains { $0.range.overlaps(inner) }
        }
        guard !Unit.isSpace(units[inner.lowerBound]), !Unit.isSpace(units[inner.upperBound - 1]),
              units[inner].contains(where: { Unit.isAlphanumeric($0) || $0 >= 0x80 }) else {
            return false
        }
        return open.lowerBound == 0 || Unit.opensAfter(units[open.lowerBound - 1])
    }

    private func runStart(of delimiter: UInt16, endingAt end: Int) -> Int {
        var start = end
        while start > 0, units[start - 1] == delimiter {
            start -= 1
        }
        return start
    }

    /// Whether no span or origin covers `range`: its characters were typed as they are.
    private func isPlain(_ range: Range<Int>) -> Bool {
        !content.spans.contains { $0.range.overlaps(range) } && !content.origins.contains { $0.displayRange.overlaps(range) }
    }

    private func hasHardBreak(in range: Range<Int>) -> Bool {
        units[range].contains(Unit.hardBreak)
    }

    /// The content without `open` and `close`, `inner` taking `style`.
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
