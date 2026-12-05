import Foundation

extension InlineBuilder {
    /// The label `[^label]`, all of `source`, names, or `nil` where `source` isn't one (a reference whose label runs over
    /// a line ending).
    static func footnoteLabel(in source: String) -> String? {
        guard source.hasPrefix("[^"), source.hasSuffix("]"), source.utf8.count > 3 else {
            return nil
        }
        let label = source.dropFirst(2).dropLast()
        return label.contains(where: \.isNewline) ? nil : String(label)
    }

    /// Whether `content` holds a `[^` whose brackets run over a line ending before the `]` closing them (`[^1\n]`):
    /// cmark-gfm misplaces that reference, and the text it swallowed would go. A reference runs from the last `[` its `]`
    /// closes, past brackets nested in it and escaped ones. Code spans and what may be an autolink or HTML (`<a`, `</`,
    /// `<!`) hold no brackets, as for cmark; rarer ways to hide one from this count aren't followed, which
    /// `misplacesFootnoteReference` catches where cmark misplaces one.
    static func holdsReferenceOverLineEnd(_ content: [UInt8]) -> Bool {
        // Each open `[`: whether it opens `[^`, and the line endings before it.
        var open: [(footnote: Bool, lineEnds: Int)] = []
        var lineEnds = 0
        // Backtick run lengths with no closing run past where they were last looked for: none further on either. So too
        // a `>` once none is found.
        var unclosedRuns: Set<Int> = []
        var noTagEnd = false
        var index = 0
        while index < content.count {
            let next = index + 1 < content.count ? content[index + 1] : 0
            var skipped: Range<Int>?
            switch content[index] {
            case UInt8(ascii: "\\"):
                // An escaped character is text; a line ending after a backslash is a hard break, still a line's end.
                index += next == 0x0A || next == 0x0D ? 0 : 1
            case 0x0A, 0x0D:
                lineEnds += 1
            case UInt8(ascii: "`"):
                let run = content[index...].prefix { $0 == UInt8(ascii: "`") }.count
                if !unclosedRuns.contains(run), let end = codeSpanEnd(in: content, after: index + run, run: run) {
                    skipped = index..<end
                } else {
                    unclosedRuns.insert(run)
                    index += run - 1
                }
            case UInt8(ascii: "<") where !noTagEnd && (isASCIILetter(next) || next == UInt8(ascii: "/") || next == UInt8(ascii: "!")):
                skipped = content[index...].firstIndex(of: UInt8(ascii: ">")).map { index..<($0 + 1) }
                noTagEnd = skipped == nil
            case UInt8(ascii: "["):
                open.append((next == UInt8(ascii: "^"), lineEnds))
            case UInt8(ascii: "]"):
                if let closed = open.popLast(), closed.footnote, closed.lineEnds != lineEnds {
                    return true
                }
            default:
                break
            }
            if let skipped {
                lineEnds += content[skipped].count { $0 == 0x0A || $0 == 0x0D }
                index = skipped.upperBound
            } else {
                index += 1
            }
        }
        return false
    }

    /// Where a code span opened by a run of `run` backticks ends, past its closing run of as many, which starts at or
    /// after `start`; `nil` where none closes it.
    private static func codeSpanEnd(in content: [UInt8], after start: Int, run: Int) -> Int? {
        var index = start
        while index < content.count {
            guard content[index] == UInt8(ascii: "`") else {
                index += 1
                continue
            }
            let length = content[index...].prefix { $0 == UInt8(ascii: "`") }.count
            if length == run {
                return index + length
            }
            index += length
        }
        return nil
    }

    private static func isASCIILetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) >= UInt8(ascii: "a") && (byte | 0x20) <= UInt8(ascii: "z")
    }

    /// What a reference no note defines shows, `source` being all of it: as written, as cmark-gfm turns it back to text
    /// (entities and escapes in its label too), but for a backslash escaping its `^` (`[\^m]`, which cmark-gfm takes as
    /// a reference too) or more, its text as the block read with footnotes off shows it (a link's or not).
    /// `nil` where that read would find more in it than text (an entity, a style, a link), which the block is read so for
    /// instead.
    static func shownText(ofReference source: String) -> String? {
        guard !source.hasPrefix("[^") else {
            return source
        }
        var shown = ""
        var escaping = false
        for character in source {
            if !escaping, character == "\\" {
                escaping = true
                continue
            }
            if escaping, !MarkdownEscaper.escapable.contains(character) {
                shown.append("\\")
            } else if !escaping, !shown.isEmpty, Self.startsSyntax.contains(character) {
                return nil
            }
            escaping = false
            shown.append(character)
        }
        return escaping ? shown + "\\" : shown
    }

    /// The characters past a reference's `[` that may start inline syntax, unescaped.
    private static let startsSyntax = Set("*_`<&![~")
}
