import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A leaf's summary after a replacement, counted around it, against the whole text counted again.
struct LeafSummaryEditTests {
    private static let pieces = ["word", "it's", " ", "  ", ", ", ".", "🙂", "日本語", "\u{2028}", "\n", "<b>", "x9", "-"]

    @Test(arguments: [false, true])
    func aSummaryCountedAroundAnEditMatchesOneOfTheWhole(code: Bool) {
        var generator = SeededGenerator(seed: code ? 31 : 17)
        let start = code ? "```\nlet a = 1\nlet b = 2\n```\n" : "Some <b>bold</b> words, and 🙂 more.\n"
        var document = MarkdownParser.parse(SourceBuffer(start))
        for _ in 0..<400 {
            let length = document.content(at: 0).length
            let lower = Int.random(in: 0...length, using: &generator)
            let upper = min(length, lower + Int.random(in: 0...6, using: &generator))
            let string = (0..<Int.random(in: 0...3, using: &generator)).map { _ in Self.pieces.randomElement(using: &generator)! }.joined()
            guard document.replaceText(in: lower..<upper, ofLeaf: 0, with: code ? string : string.replacingOccurrences(of: "\n", with: "")) else {
                continue
            }
            let leaf = document.leaves[0]
            let whole = MarkdownDocument.summary(of: document.content(at: 0))
            #expect(leaf.summary.displayLength == whole.displayLength)
            #expect(leaf.summary.breaks == whole.breaks)
            #expect(leaf.summary.words == whole.words)
            if leaf.summary != whole {
                return
            }
        }
    }
}
