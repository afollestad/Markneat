import Foundation

/// Backslash escapes that keep text from reading as Markdown syntax.
enum MarkdownEscaper {
    /// Every ASCII punctuation character CommonMark lets a backslash escape.
    static let escapable = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")

    /// Escapes `text`'s characters that would start inline syntax. `before` and `after` are the characters around it, as
    /// written where known (`after` is `nil` when nothing or unknown markup follows), which decide whether an `_` is
    /// intraword (and so literal) and a `\` text. `safe` escapes every punctuation mark.
    /// `definable` says whether a `]:` in the text could end a link definition's label (the paragraph opens with `[` and the
    /// text is on its first line); by default, when the text itself opens the paragraph with `[`. `inLinkText` says the
    /// text is inside a link's or image's `[…]`, where any bracket could end the text or start another link.
    /// `footnotes` says how footnote markers would read the text (`FootnoteEscapes`).
    static func escapeInline(
        _ text: Substring,
        before: Character?,
        after: Character?,
        safe: Bool,
        definable: Bool? = nil,
        inLinkText: Bool = false,
        footnotes: FootnoteEscapes = FootnoteEscapes()
    ) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var previous = before
        var index = text.startIndex
        // Text opening a paragraph with `[` could make a link definition of it, if a `]:` closed that bracket.
        let definable = definable ?? (before == nil && text.first == "[")
        while index < text.endIndex {
            let character = text[index]
            let next = (text.index(after: index) < text.endIndex ? text[text.index(after: index)] : after).map(baseCharacter)
            if character.isNewline {
                // A line break in the text itself (from `&#10;`), not one between source lines.
                result += character.unicodeScalars.map { "&#\($0.value);" }.joined()
                previous = character
                index = text.index(after: index)
                continue
            }
            // As Markdown reads it: by its first scalar, which a combining mark after it (`*́`) leaves the same.
            let read = baseCharacter(character)
            let escapes = if safe {
                escapable.contains(read)
            } else {
                (inLinkText && (read == "[" || read == "]"))
                    || (index == text.startIndex && footnotes.marker?.needsEscape(read, next: next) == true)
                    || (read == "[" && footnotes.readsAsMarker(text[index...]))
                    // swift-cmark opens an attribute at `^[` (`^[text](attrs)`), so `^[^1]` reads as text and `^[a](u)` as raw.
                    || (read == "^" && next == "[")
                    // A `]` ending the text before a marker: the marker's `[^` is no label it would take.
                    || (!(read == "]" && footnotes.precedesMarker && text.index(after: index) == text.endIndex)
                        && needsEscape(read, previous: previous, next: next, rest: text[index...], definable: definable))
            }
            if escapes {
                result.append("\\")
            }
            result.append(character)
            previous = character
            index = text.index(after: index)
        }
        return result
    }

    /// Escapes the start of each line that would otherwise open a block (a heading, quote, list item, fence, thematic
    /// break, or setext underline) instead of continuing a paragraph. Leading whitespace goes too: CommonMark drops it
    /// from paragraph lines, and four spaces on the first line would start code. Lines whose indices are in `kept`
    /// start inside a piece written whole (raw HTML, a code span), where an escape would be text, and stay as they are.
    static func protectLineStarts(_ markdown: String, keeping kept: Set<Int> = []) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
            kept.contains(index) ? String(line) : protectLineStart(line.drop { $0 == " " || $0 == "\t" }, isFirst: index == 0)
        }.joined(separator: "\n")
    }

    /// Whether `character`, outside safe mode, would start inline syntax where it stands.
    private static func needsEscape(_ character: Character, previous: Character?, next: Character?, rest: Substring, definable: Bool) -> Bool {
        switch character {
        case "\\":
            // Before a letter or digit it's text (`\frac`, `\alpha`); before punctuation or a line's end it'd escape or
            // break. Where what's written next isn't known (`after` is `nil`), it's escaped.
            guard let next else {
                return true
            }
            return next.isWhitespace || escapable.contains(next)
        case "`", "*", "<", "~":
            return true
        case "[":
            // A `[` opens nothing without a `]` that's escaped where it would close a link; left alone, a footnote
            // reference that reads as text (`[^1]`, `FootnoteEscapes.readsAsMarker`) or a wiki link (`[[Page]]`) reads
            // as written elsewhere too.
            return false
        case "]":
            // Before `(` it would close an inline link, before `[` a full reference (but not before `[^`, a footnote,
            // or `[[`, a label can't start with), and before `:` a definition (only at the paragraph's start, where
            // `definable` says the text opens with `[`).
            switch next {
            case "(":
                return true
            case "[":
                let label = rest.dropFirst(2).first
                return label != "^" && label != "["
            case ":":
                return definable
            default:
                return false
            }
        case "_":
            return !(previous?.isLetterOrDigit == true && next?.isLetterOrDigit == true)
        case "&":
            return startsEntity(rest)
        default:
            return false
        }
    }

    /// `character`'s first scalar when that's ASCII and marks follow it in the one character (`>` and a combining
    /// acute): Markdown reads syntax byte by byte, so the mark doesn't change what it starts.
    private static func baseCharacter(_ character: Character) -> Character {
        let scalars = character.unicodeScalars
        guard scalars.count > 1, let first = scalars.first, first.isASCII else {
            return character
        }
        return Character(first)
    }

    /// A code fence's info string as written: cmark reads backslash escapes and entities there too, byte by byte, so a
    /// `\` before ASCII punctuation is escaped (the language read from `a\\*b` is `a\*b`), and a `&` starting an entity
    /// is written `&amp;` (a backslash doesn't keep cmark from reading an entity there); the rest stays as typed.
    static func escapeInfo(_ info: String) -> String {
        let scalars = Array(info.unicodeScalars)
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let rest = scalars[(index + 1)...]
            if scalar == "\\", let next = rest.first, asciiPunctuation.contains(next) {
                result.append("\\")
            } else if scalar == "&", endsEntity(rest) {
                result.append(contentsOf: "&amp;".unicodeScalars)
                continue
            }
            result.append(scalar)
        }
        return String(result)
    }

    private static let asciiPunctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".unicodeScalars)

    /// Whether `scalars`, what follows a `&`, complete an entity or numeric character reference, read byte by byte.
    private static func endsEntity(_ scalars: ArraySlice<Unicode.Scalar>) -> Bool {
        let body = scalars.prefix { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "#") }
        return !body.isEmpty && scalars.dropFirst(body.count).first == ";"
    }

    /// Whether `text` (starting with `&`) reads as an entity or numeric character reference.
    private static func startsEntity(_ text: Substring) -> Bool {
        let body = text.dropFirst().prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "#") }
        return !body.isEmpty && text.dropFirst(body.count + 1).first == ";"
    }

    private static func protectLineStart(_ line: Substring, isFirst: Bool) -> String {
        guard let first = line.first else {
            return ""
        }
        let rest = line.dropFirst()
        switch baseCharacter(first) {
        case "#":
            // Only one to six `#`s and then a space or the line's end make a heading; a tag (`#daily`) stays as it is.
            let hashes = line.prefix { $0 == "#" }.count
            let after = line.dropFirst(hashes).first
            if hashes <= 6, after == nil || after == " " || after == "\t" {
                return "\\" + line
            }
        case ">":
            return "\\" + line
        case "-", "+", "*":
            if rest.first == nil || rest.first == " " || rest.first == "\t" || isThematicBreak(line) || isSetextUnderline(line) {
                return "\\" + line
            }
        case "=":
            if !isFirst, isSetextUnderline(line) {
                return "\\" + line
            }
        case "_":
            if isThematicBreak(line) {
                return "\\" + line
            }
        case "`", "~":
            // A backtick fence's info string can't hold a backtick, so a code span closing on its line opens none.
            let run = line.prefix { $0 == first }
            if run.count >= 3, first == "~" || !line.dropFirst(run.count).contains("`") {
                return "\\" + line
            }
        default:
            let digits = line.prefix { $0.isASCII && $0.isNumber }
            let delimiter = line.dropFirst(digits.count).first
            // Past the first line, only a list starting at 1 can interrupt the paragraph.
            if (1...9).contains(digits.count), delimiter == "." || delimiter == ")", isFirst || Int(digits) == 1 {
                let after = line.dropFirst(digits.count + 1).first
                if after == nil || after == " " || after == "\t" {
                    return digits + "\\" + line.dropFirst(digits.count)
                }
            }
        }
        return String(line)
    }

    private static func isThematicBreak(_ line: Substring) -> Bool {
        guard let marker = line.first, "-*_".contains(marker) else {
            return false
        }
        let marks = line.filter { $0 != " " && $0 != "\t" }
        return marks.count >= 3 && marks.allSatisfy { $0 == marker }
    }

    private static func isSetextUnderline(_ line: Substring) -> Bool {
        guard let marker = line.first, marker == "=" || marker == "-" else {
            return false
        }
        let body = line.prefix { $0 == marker }
        return line.dropFirst(body.count).allSatisfy { $0 == " " || $0 == "\t" }
    }
}

/// What footnotes change in escaping a piece of text (`MarkdownEscaper.escapeInline`), in a block that may read
/// `[^label]` as a marker.
struct FootnoteEscapes {
    /// Whether a footnote label is defined, where `[^label]` text would read as its marker.
    var defines: (Substring) -> Bool = { _ in false }
    /// Whether the document defines any note, so the block may be read with footnotes on: there `[^` text whose label
    /// runs past the piece, into a style or an atom, would read as one (undefined) reference holding that syntax as text.
    var mayRead = false
    /// The marker the text comes right after, and whether that starts a line.
    var marker: FootnoteMarkerEdge?
    /// Whether a marker is written right after the text, whose `[^` a `]` before it doesn't take for a label.
    var precedesMarker = false

    /// Whether `rest`, starting with `[`, would read as (part of) a footnote reference: `[^label]` for a note defined, or,
    /// where notes may be read (`mayRead`), `[^` with no end in the piece, or a label holding a character that would be
    /// escaped, which a reference shows as written, backslash and all.
    func readsAsMarker(_ rest: Substring) -> Bool {
        guard rest.dropFirst().first == "^" else {
            return false
        }
        let label = rest.dropFirst(2).prefix { !$0.utf16.contains(where: InlineContent.endsFootnoteLabel) }
        let after = rest.dropFirst(2 + label.count)
        if after.isEmpty {
            return mayRead
        }
        guard !label.isEmpty, after.first == "]" else {
            return false
        }
        return defines(label) || mayRead && label.contains(where: Self.escapedInLabels.contains)
    }

    /// The characters text is written escaped for that a label may hold: by `MarkdownEscaper.escapeInline`, and `!`
    /// before `[` and a cell's `|` by `InlineSerializer`.
    private static let escapedInLabels = Set("*_`<&\\~!|")
}

/// Where text written right after a footnote's marker (`[^label]`) stands, which a few characters there would change.
struct FootnoteMarkerEdge {
    /// Whether the marker starts its line (past blanks), where `[^label]:` opens a note's definition.
    var startsLine: Bool

    /// Whether `character`, the first written after the marker, would change what it reads as: `(` makes it an inline
    /// link, `[` (but `[^`, another marker) a reference link's text, and `:` where it starts its line a note's
    /// definition. A marker whose key a link's definition takes too (`[ ^x]: /u`), or right before a link whose text is
    /// a defined label (`[^1][docs](/u)`), reads as a link: its save reads the file again.
    func needsEscape(_ character: Character, next: Character?) -> Bool {
        switch character {
        case "(":
            true
        case "[":
            next != "^"
        case ":":
            startsLine
        default:
            false
        }
    }
}

private extension Character {
    var isLetterOrDigit: Bool { isLetter || isNumber }
}
