import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// Several replacements in a paragraph at once (Replace All) leave what replacing each in turn, the last first, would.
struct InlineReplacementTests {
    static let paragraphs = [
        (0..<300).map { "w\($0)" }.joined(separator: " "),
        "Some **bold words** and *em* with [a link](https://a.com) near https://example.com/path. Then `code`\nsoft line\\\n"
            + "hard break, ![an image](i.png) and <b>raw</b> ~~gone~~ text, www.example.org, mail@example.com end.",
        (0..<40).map { $0 % 3 == 0 ? "**w\($0)**" : $0 % 5 == 0 ? "https://x\($0).com." : "w\($0)é👍" }.joined(separator: "\n"),
        // Bare links, a line each, the matches in and against them.
        (0..<80).map { $0 % 4 == 0 ? "see http://h\($0).com/p?q=1." : "http://h\($0).com/w1" }.joined(separator: "\n"),
        // Runs that many edits land in at once.
        "**" + (0..<60).map { "w\($0)" }.joined(separator: " ") + "** and ["
            + (0..<60).map { "*v\($0)*" }.joined(separator: " ") + "](https://a.com) then https://z.com/w1, end"
    ]

    static let replacements = ["", "x", "word", "https://y.com", ".", " ", "é", "👍", "w1", "http://", "https://", "\u{2028}"]

    @Test(arguments: paragraphs.indices)
    func replacingTogetherLeavesWhatReplacingInTurnWould(paragraph: Int) throws {
        let document = MarkdownParser.parse(SourceBuffer(Self.paragraphs[paragraph] + "\n"))
        let inline = document.content(at: 0).asInline
        let units = Array(inline.text.utf16)
        var generator = SeededGenerator(seed: UInt64(41 + paragraph))
        for _ in 0..<200 {
            var edits: [(range: Range<Int>, string: String)] = []
            var offset = units.count
            while offset > 0, edits.count < 40 {
                let upper = Int.random(in: max(0, offset - 30)...offset, using: &generator)
                let lower = Int.random(in: max(0, upper - 6)...upper, using: &generator)
                // Whole characters only, as find's matches are, which can touch but never share a start.
                guard Self.isBoundary(lower, in: units), Self.isBoundary(upper, in: units),
                      lower < upper || edits.last?.range.lowerBound != upper else {
                    offset = lower - 1
                    continue
                }
                edits.append((lower..<upper, Self.replacements.randomElement(using: &generator) ?? ""))
                offset = lower < upper ? lower : lower - 1
            }
            let inTurn = edits.reduce(inline) { $0.replacing($1.range, with: $1.string) }
            #expect(inline.replacing(edits) == inTurn)
        }
    }

    @Test
    func replacingEveryMatchInPlainTextTogetherShiftsWhatFollows() {
        let document = MarkdownParser.parse(SourceBuffer(Self.paragraphs[0] + "\nmore https://z.com\n"))
        let inline = document.content(at: 0).asInline
        let text = inline.text as NSString
        var edits: [(range: Range<Int>, string: String)] = []
        var found = text.range(of: "w1")
        while found.location != NSNotFound {
            edits.insert((found.location..<NSMaxRange(found), "Z"), at: 0)
            found = text.range(of: "w1", range: NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found)))
        }
        let replaced = inline.replacing(edits)
        #expect(replaced == edits.reduce(inline) { $0.replacing($1.range, with: $1.string) })
        #expect(replaced.text == inline.text.replacingOccurrences(of: "w1", with: "Z"))
    }

    private static func isBoundary(_ offset: Int, in units: [UInt16]) -> Bool {
        offset == units.count || !UTF16.isTrailSurrogate(units[offset])
    }
}
