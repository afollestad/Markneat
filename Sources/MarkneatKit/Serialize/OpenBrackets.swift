import Foundation

/// The `[`s Markdown written so far leaves open, as cmark-gfm's bracket stack holds them: while one opening a link or
/// an image is open, cmark-gfm links no bare URL or `www.` link (`autolink.c`'s `match`), whether or not it ends up a
/// link's; an attribute's `^[` doesn't stop it. `InlineSerializer` writes such a link in a form that holds anywhere
/// while one is open.
struct OpenBrackets {
    /// Each open bracket, innermost last: whether it opens a link or an image.
    private var stack: [Bool] = []

    /// Whether a bare URL or `www.` link written now would stay text.
    var blockBareLinks: Bool {
        stack.contains(true)
    }

    /// Takes in `piece`, written next: each unescaped `[` opens a bracket and each `]` closes the last one open.
    /// Brackets in a code span are its text; so are those in a link's destination and title after its `](`, and those
    /// inside a tag (an autolink's too): a `<` before a letter, `/`, `!`, or `?`, through the next `>`.
    mutating func note(_ piece: String) {
        guard piece.utf8.contains(where: { $0 == 0x5B || $0 == 0x5D }) else {
            return
        }
        let bytes = Array(piece.utf8)
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x5C:
                index += 1
            case 0x5E where index + 1 < bytes.count && bytes[index + 1] == 0x5B:
                stack.append(false)
                index += 1
            case 0x5B:
                stack.append(true)
            case 0x5D:
                _ = stack.popLast()
                if index + 1 < bytes.count, bytes[index + 1] == 0x28 {
                    index = Self.endOfDestination(in: bytes, from: index + 1) - 1
                }
            case 0x3C where index + 1 < bytes.count && Self.opensTag(bytes[index + 1]):
                index = bytes[index...].firstIndex(of: 0x3E) ?? bytes.count - 1
            case 0x60:
                index = Self.endOfCode(in: bytes, from: index) - 1
            default:
                break
            }
            index += 1
        }
    }

    private static func opensTag(_ byte: UInt8) -> Bool {
        (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || [0x2F, 0x21, 0x3F].contains(byte)
    }

    /// Where a code span opening with the backticks at `start` ends: past its closing run of as many; just past the
    /// opening run, literal backticks, where none closes it.
    private static func endOfCode(in bytes: [UInt8], from start: Int) -> Int {
        let run = bytes[start...].prefix { $0 == 0x60 }.count
        var close = start + run
        while close < bytes.count {
            let closing = bytes[close...].prefix { $0 == 0x60 }.count
            if closing == run {
                return close + run
            }
            close += max(closing, 1)
        }
        return start + run
    }

    /// Where a link's `(destination "title")` starting at `start` ends: past its closing `)`, quotes, angle brackets,
    /// nested parentheses, and escapes taken into account; the piece's end where it doesn't close.
    private static func endOfDestination(in bytes: [UInt8], from start: Int) -> Int {
        var depth = 0
        var closer: UInt8?
        var index = start
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x5C {
                index += 2
                continue
            }
            if let quote = closer {
                closer = byte == quote ? nil : quote
            } else if byte == 0x22 || byte == 0x27 {
                closer = byte
            } else if byte == 0x3C {
                closer = 0x3E
            } else if byte == 0x28 {
                depth += 1
            } else if byte == 0x29 {
                depth -= 1
                if depth == 0 {
                    return index + 1
                }
            }
            index += 1
        }
        return bytes.count
    }
}
