import Foundation

/// Backslash escapes that keep text from reading as Markdown syntax.
enum MarkdownEscaper {
    /// Every ASCII punctuation character CommonMark lets a backslash escape.
    static let escapable = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")

    /// Escapes `text`'s characters that would start inline syntax. `before` and `after` are the display characters
    /// around it, which decide whether an `_` is intraword (and so literal). `safe` escapes every punctuation mark.
    static func escapeInline(_ text: Substring, before: Character?, after: Character?, safe: Bool) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var previous = before
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index) < text.endIndex ? text[text.index(after: index)] : after
            if character.isNewline {
                // A line break in the text itself (from `&#10;`), not one between source lines.
                result += character.unicodeScalars.map { "&#\($0.value);" }.joined()
                previous = character
                index = text.index(after: index)
                continue
            }
            if needsEscape(character, previous: previous, next: next, rest: text[index...], safe: safe) {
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
    /// from paragraph lines, and four spaces on the first line would start code.
    static func protectLineStarts(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
            protectLineStart(line.drop { $0 == " " || $0 == "\t" }, isFirst: index == 0)
        }.joined(separator: "\n")
    }

    private static func needsEscape(_ character: Character, previous: Character?, next: Character?, rest: Substring, safe: Bool) -> Bool {
        if safe {
            return escapable.contains(character)
        }
        switch character {
        case "\\", "`", "*", "[", "]", "<", "~":
            return true
        case "_":
            return !(previous?.isLetterOrDigit == true && next?.isLetterOrDigit == true)
        case "&":
            return startsEntity(rest)
        default:
            return false
        }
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
        switch first {
        case "#", ">":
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
            if (1...9).contains(digits.count), delimiter == "." || delimiter == ")" {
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

private extension Character {
    var isLetterOrDigit: Bool { isLetter || isNumber }
}
