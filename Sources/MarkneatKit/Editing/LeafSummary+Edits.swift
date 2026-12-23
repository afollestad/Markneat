import Foundation

extension MarkdownDocument {
    /// `summary`, `old`'s, as `summary(of:)` counts `new`: `old` with `range` of its text replaced by `string`, counted
    /// only around the edit, as a keystroke in a 10 MB paragraph can afford. `nil` where it can't be (a table row, a raw
    /// span by the edit, no break between words near it) and the whole is counted again.
    static func summary(
        _ summary: LeafSummary, of old: LeafContent, replacing range: Range<Int>, with string: String, giving new: LeafContent
    ) -> LeafSummary? {
        let oldText: String
        switch old {
        case .text(let text):
            oldText = text
        case .inline(let inline):
            oldText = inline.text
        case .cells, .none:
            return nil
        }
        let delta = string.utf16.count - range.count
        var result = summary
        result.displayLength += delta
        result.breaks += InlineMeasure.countBreaks(in: string)
            - InlineMeasure.countBreaks(in: String(decoding: oldText.utf16Units(in: range), as: UTF16.self))
        guard case .inline(let before) = old else {
            return result
        }
        // Raw spans count no words (`PlainTextProjection.wordText(of:)`), so one in the window would need blanking.
        guard case .inline(let after) = new, let window = wordWindow(around: range, in: oldText) else {
            return nil
        }
        let shifted = window.lowerBound..<(window.upperBound + delta)
        func touchesRaw(_ inline: InlineContent, _ window: Range<Int>) -> Bool {
            inline.spans.indices.contains { number in
                let range = inline.spans[number].range
                guard range.lowerBound <= window.upperBound, range.upperBound >= window.lowerBound, case .raw = inline.spans[number].style else {
                    return false
                }
                return true
            }
        }
        guard !touchesRaw(before, window), !touchesRaw(after, shifted) else {
            return nil
        }
        result.words += words(in: shifted, of: after.text) - words(in: window, of: oldText)
        return result
    }

    /// How far, past a word's length, `wordWindow(around:in:)` looks for a break.
    private static let windowReach = 4_096

    /// `range` of `text` widened to an ASCII character that's no part of a word on either side (or the text's edge),
    /// which no word counted runs across (`InlineMeasure.countWords(in:)`), so the words in it change apart from the rest.
    /// Not past `windowReach` units, which a paragraph with no spaces (CJK) would run to.
    private static func wordWindow(around range: Range<Int>, in text: String) -> Range<Int>? {
        let units = text.utf16
        var lower = units.index(units.startIndex, offsetBy: range.lowerBound)
        var start = range.lowerBound
        while start > 0 {
            guard range.lowerBound - start < windowReach else {
                return nil
            }
            let previous = units.index(before: lower)
            if breaksWords(units[previous]) {
                break
            }
            lower = previous
            start -= 1
        }
        var upper = units.index(lower, offsetBy: range.upperBound - start)
        var end = range.upperBound
        while upper < units.endIndex, !breaksWords(units[upper]) {
            guard end - range.upperBound < windowReach else {
                return nil
            }
            upper = units.index(after: upper)
            end += 1
        }
        return start..<end
    }

    /// Whether `unit` is an ASCII character no word holds.
    private static func breaksWords(_ unit: UInt16) -> Bool {
        guard unit < 0x80 else {
            return false
        }
        let byte = UInt8(unit)
        return !(byte.isASCIILetterOrDigit || byte == UInt8(ascii: "'"))
    }

    private static func words(in range: Range<Int>, of text: String) -> Int {
        let units = text.utf16
        let lower = units.index(units.startIndex, offsetBy: range.lowerBound)
        let upper = units.index(lower, offsetBy: range.count)
        return InlineMeasure.countWords(in: text[lower..<upper].utf8)
    }
}

private extension UInt8 {
    var isASCIILetterOrDigit: Bool {
        (self >= UInt8(ascii: "a") && self <= UInt8(ascii: "z")) || (self >= UInt8(ascii: "A") && self <= UInt8(ascii: "Z"))
            || (self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9"))
    }
}
