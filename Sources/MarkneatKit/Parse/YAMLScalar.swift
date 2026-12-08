import Foundation

/// The one-line YAML scalars front matter's header reads and writes (`FrontMatterFields`): plain, single-quoted, and
/// double-quoted. Block scalars are `FrontMatterFields`' to read and write; anything tagged, anchored, or aliased is left as written.
enum YAMLScalar {
    enum Style: Sendable, Equatable {
        case plain
        case single
        case double
    }

    /// Characters a plain scalar can't start with: YAML reads each as the start of other syntax.
    private static let indicators: Set<Character> = ["-", "?", ":", ",", "[", "]", "{", "}", "#", "&", "*", "!", "|", ">", "'", "\"", "%", "@", "`"]
    /// Of those, the ones a plain scalar may start with when a non-space follows (`-5`, `:x`).
    private static let leadingWhenFollowed: Set<Character> = ["-", "?", ":"]
    /// What YAML reads as no value at all.
    static let nulls: Set<String> = ["~", "null", "Null", "NULL"]
    private static let flowIndicators: Set<Character> = [",", "[", "]", "{", "}"]

    /// Whether plain text as written reads as one scalar: it doesn't start other YAML syntax (a list, a map, an anchor, a
    /// block scalar) or hold a key's `: `. Empty text does.
    static func readsAsPlain(_ raw: String) -> Bool {
        guard let first = raw.first else {
            return true
        }
        if indicators.contains(first) {
            guard leadingWhenFollowed.contains(first), let second = raw.dropFirst().first, !second.isWhitespace else {
                return false
            }
        }
        return !raw.contains(": ") && !raw.contains(":\t")
    }

    /// A quoted scalar starting at `start` in `line`, decoded, and where its closing quote ends; nil when it doesn't close
    /// on the line.
    static func readQuoted(_ line: Substring, from start: Substring.Index) -> (value: String, end: Substring.Index)? {
        let quote = line[start]
        var value = ""
        var index = line.index(after: start)
        while index < line.endIndex {
            let character = line[index]
            if quote == "'" {
                if character == "'" {
                    let next = line.index(after: index)
                    if next < line.endIndex, line[next] == "'" {
                        value.append("'")
                        index = line.index(after: next)
                        continue
                    }
                    return (value, next)
                }
                value.append(character)
                index = line.index(after: index)
                continue
            }
            if character == "\"" {
                return (value, line.index(after: index))
            }
            if character == "\\" {
                guard let (decoded, next) = escape(in: line, at: index) else {
                    return nil
                }
                value.append(decoded)
                index = next
                continue
            }
            value.append(character)
            index = line.index(after: index)
        }
        return nil
    }

    /// The text `value` is written as: plain when `style` is plain and the text reads back the same, otherwise quoted
    /// (single quotes only for one line, keeping `style`'s quotes when it has them).
    static func encode(_ value: String, style: Style, inFlow: Bool = false) -> String {
        switch style {
        case .plain where isPlainSafe(value, inFlow: inFlow):
            return value
        case .single where !hasControl(value):
            return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
        default:
            return doubleQuoted(value)
        }
    }

    /// Whether `value` reads back as itself written plain, in a block or (`inFlow`) inside `[…]`.
    static func isPlainSafe(_ value: String, inFlow: Bool) -> Bool {
        guard let first = value.first, let last = value.last, !first.isWhitespace, !last.isWhitespace, last != ":" else {
            return false
        }
        if indicators.contains(first) {
            let second = value.dropFirst().first
            guard leadingWhenFollowed.contains(first), let second, !second.isWhitespace, !(inFlow && flowIndicators.contains(second)) else {
                return false
            }
        }
        let breaksSyntax = value.contains(": ") || value.contains(" #") || value.contains(":\t") || value.contains("\t#")
        if nulls.contains(value) || breaksSyntax || hasControl(value) {
            return false
        }
        return !inFlow || !value.contains(where: flowIndicators.contains)
    }

    /// YAML 1.1 readers (Jekyll's) take U+2028 and U+2029 for line breaks, so they count as control characters, which
    /// only double quotes write.
    static func isBreakOrControl(_ scalar: Unicode.Scalar) -> Bool {
        [.control, .lineSeparator, .paragraphSeparator].contains(scalar.properties.generalCategory)
    }

    private static func hasControl(_ value: String) -> Bool {
        value.unicodeScalars.contains(where: isBreakOrControl)
    }

    private static func doubleQuoted(_ value: String) -> String {
        var written = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"":
                written += "\\\""
            case "\\":
                written += "\\\\"
            case "\n":
                written += "\\n"
            case "\t":
                written += "\\t"
            case "\r":
                written += "\\r"
            case "\u{2028}":
                written += "\\L"
            case "\u{2029}":
                written += "\\P"
            default:
                if scalar.properties.generalCategory == .control {
                    written += String(format: "\\u%04X", scalar.value)
                } else {
                    written.unicodeScalars.append(scalar)
                }
            }
        }
        return written + "\""
    }

    /// A double-quoted scalar's escape at `index` (its backslash), and where the text after it starts.
    private static func escape(in line: Substring, at index: Substring.Index) -> (String, Substring.Index)? {
        let code = line.index(after: index)
        guard code < line.endIndex else {
            return nil
        }
        let after = line.index(after: code)
        let simple: [Character: String] = [
            "0": "\0", "a": "\u{07}", "b": "\u{08}", "t": "\t", "\t": "\t", "n": "\n", "v": "\u{0B}", "f": "\u{0C}", "r": "\r",
            "e": "\u{1B}", " ": " ", "\"": "\"", "/": "/", "\\": "\\", "N": "\u{85}", "_": "\u{A0}", "L": "\u{2028}", "P": "\u{2029}"
        ]
        if let decoded = simple[line[code]] {
            return (decoded, after)
        }
        let digits = switch line[code] {
        case "x": 2
        case "u": 4
        case "U": 8
        default: 0
        }
        guard digits > 0, let end = line.index(after, offsetBy: digits, limitedBy: line.endIndex),
              let value = UInt32(line[after..<end], radix: 16), let scalar = Unicode.Scalar(value) else {
            return nil
        }
        return (String(Character(scalar)), end)
    }
}
