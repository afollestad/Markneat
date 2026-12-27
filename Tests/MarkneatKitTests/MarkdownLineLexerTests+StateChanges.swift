import Foundation
import Testing

@testable import MarkneatKit

/// `MarkdownLineLexer.stateChanges(in:)`, which a source highlighter takes every line's state from at load: it must read
/// the same states as lexing each line in turn, the way the highlighter reads them from its text view.
extension MarkdownLineLexerTests {
    static let stateChangeTexts: [String] = [
        "---\ntitle: x\n...\n\n```swift\nlet a = 1\n```\nafter\n",
        "Text with `code` and ``more``\n\n~~~\n```\nstill code\n~~~~\n\ndone",
        "> ```\n> quoted\nleft the quote\n```\nopen to the end",
        "- item\n\n  ```\n  code\n  ```\n- next\r\n```\r\ncrlf\r\n```\r\n\rlone return\r```\r",
        "Separators\u{2028}```\u{2028}code\u{2029}```\u{2028}x\u{85}```\u{85}y",
        "Emoji 😀👍🏽\n```\n😀 inside 中文\n```\n中文 after 😀\n````\n```\nnot closed by three\n````\n",
        "``` with `backtick` info\nnot a fence\n```\nreal\n```\n",
        "",
        "```",
        "---\n",
        "---\n\n# Title\n```\ncode\n",
        "```\ncode\n```\n",
        "```\ncode\n```\u{2028}"
    ]

    @Test(arguments: stateChangeTexts + Fixtures.files.map { String(utf8: $0.source.bytes) })
    func stateChangesReadEveryLineAsLexingItWould(_ text: String) {
        #expect(MarkdownLineLexer.stateChanges(in: text) == lineByLine(text))
    }

    /// Each line read from an `NSString`, as the highlighter reads them: its line ending's line feed and carriage return
    /// left off. A change after the last line comes at the text's end, where an edit there starts a line.
    private func lineByLine(_ text: String) -> [MarkdownLineLexer.StateChange] {
        let string = text as NSString
        var changes = [MarkdownLineLexer.StateChange(start: 0, state: .normal)]
        var state = MarkdownLineLexer.State.normal
        var location = 0
        while location < string.length {
            let lineRange = string.lineRange(for: NSRange(location: location, length: 0))
            var end = NSMaxRange(lineRange)
            while end > lineRange.location, [0x0A, 0x0D].contains(string.character(at: end - 1)) {
                end -= 1
            }
            var units = [UInt16](repeating: 0, count: end - lineRange.location)
            string.getCharacters(&units, range: NSRange(location: lineRange.location, length: end - lineRange.location))
            let next = MarkdownLineLexer.state(after: units, startingIn: state, isFirstLine: location == 0)
            location = NSMaxRange(lineRange)
            // Ended by a line ending, a line has one after it, if only the empty one at the very end.
            let isEnded = location > lineRange.location && [0x0A, 0x0D, 0x85, 0x2028, 0x2029].contains(string.character(at: location - 1))
            if next != state {
                if isEnded {
                    changes.append(MarkdownLineLexer.StateChange(start: location, state: next))
                }
                state = next
            }
        }
        return changes
    }
}
