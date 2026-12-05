import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The spans writing asks about by offset (`InlineSerializer.SpanIndex`), indexed once rather than searched for each of
/// a long paragraph's thousands of origins.
extension MarkdownSerializerTests {
    /// Each answer is what a search of every span gives, over spans of every style, empty ones and nested ones among
    /// them, at every offset and over ranges of every length.
    @Test
    func spanIndexAnswersAsASearchOfEverySpan() {
        let parsed = MarkdownParser.parse(SourceBuffer("**a** *b* ~~s~~ `c` [d](u) ![e](f) <span>x</span> g\\\nh i  \nj k\nl<br>m\n"))
        guard case .inline(let sample) = LeafContentReader.content(of: parsed.leaves[0], in: parsed) else {
            Issue.record("Expected inline content")
            return
        }
        let styles = sample.spans.map(\.style)
        #expect(Set(styles.map { "\($0)".prefix(4) }).count >= 8)
        var generator = SeededGenerator(seed: 0x5BA1)
        for step in 0..<200 {
            let spans = (0..<Int.random(in: 0..<40, using: &generator)).map { _ in
                let start = Int.random(in: 0...60, using: &generator)
                let length = Int.random(in: 0..<4, using: &generator) == 0 ? 0 : Int.random(in: 1...12, using: &generator)
                return InlineSpan(start..<(start + length), styles[Int.random(in: 0..<styles.count, using: &generator)])
            }
            let index = InlineSerializer.SpanIndex(spans)
            let standing = spans.filter { InlineSerializer.standsForItself($0.style) }
            let lineEndings = spans.filter { span in
                switch span.style {
                case .softBreak, .hardBreak(.backslash), .hardBreak(.spaces): true
                default: false
                }
            }
            #expect(index.standingEnd == standing.map(\.range.upperBound).max(), "step \(step)")
            #expect(index.lineEndingEnds == Set(lineEndings.map(\.range.upperBound)), "step \(step)")
            #expect(index.lineEndingCovers == Set(lineEndings.flatMap { Array($0.range) }), "step \(step)")
            for offset in -1...75 {
                #expect(index.starting(at: offset) == spans.filter { $0.range.lowerBound == offset }, "step \(step) at \(offset)")
                #expect(index.ending(at: offset) == spans.filter { $0.range.upperBound == offset }, "step \(step) at \(offset)")
                let crossing = spans.contains { $0.range.lowerBound < offset && offset < $0.range.upperBound }
                #expect(index.crosses(offset) == crossing, "step \(step) at \(offset)")
                #expect(index.standsForItself(at: offset) == standing.contains { $0.range.contains(offset) }, "step \(step) at \(offset)")
                for length in [0, 1, 3, 20] {
                    let range = offset..<(offset + length)
                    #expect(index.overlaps(range) == spans.contains { $0.range.overlaps(range) }, "step \(step) over \(range)")
                    let overlapsLink = spans.contains { $0.style.isLink && $0.range.overlaps(range) }
                    #expect(index.overlapsLink(range) == overlapsLink, "step \(step) over \(range)")
                    let startingIn = spans.filter { !$0.range.isEmpty && range.contains($0.range.lowerBound) }.map { "\($0)" }.sorted()
                    #expect(index.nonEmpty(startingIn: range).map { "\($0)" }.sorted() == startingIn, "step \(step) over \(range)")
                    // As an autolink over `range` asks whether it holds another style.
                    let partly = spans.contains { other in
                        other.range.overlaps(range) && !(other.range.lowerBound <= range.lowerBound && other.range.upperBound >= range.upperBound)
                    }
                    #expect(index.hasEdge(strictlyInside: range) == partly, "step \(step) over \(range)")
                    #expect(
                        index.breaks(startingIn: range).map { "\($0)" }.sorted()
                            == spans.filter { $0.style.isBreak && range.contains($0.range.lowerBound) }.map { "\($0)" }.sorted(),
                        "step \(step) over \(range)"
                    )
                }
            }
        }
    }

    /// The wrappers open over each stretch between boundaries, and those starting or ending at an offset, are what a
    /// search of every wrapper gives, in the order given: nesting ties keep it.
    @Test
    func wrapperIndexAnswersAsASearchOfEveryWrapper() {
        let styles: [InlineStyle] = [.strong(.asterisk), .emphasis(.underscore), .underline(tag: "u"), .link(LinkSpec(destination: "u"))]
        var generator = SeededGenerator(seed: 0x3A9)
        for step in 0..<300 {
            let wrappers = (0..<Int.random(in: 0..<30, using: &generator)).map { _ in
                let start = Int.random(in: 0...50, using: &generator)
                let end = start + Int.random(in: 1...15, using: &generator)
                return InlineSpan(start..<end, styles[Int.random(in: 0..<styles.count, using: &generator)])
            }
            let index = InlineSerializer.WrapperIndex(wrappers)
            let points = Set([0, 70] + wrappers.flatMap { [$0.range.lowerBound, $0.range.upperBound] }).sorted()
            var walk = InlineSerializer.WrapperWalk(index: index)
            for (start, end) in zip(points, points.dropFirst()) {
                let active = wrappers.filter { $0.range.lowerBound <= start && $0.range.upperBound >= end }
                #expect(walk.active(from: start, to: end) == active, "step \(step) over \(start)..<\(end)")
            }
            for offset in points {
                #expect(index.starting(at: offset) == wrappers.filter { $0.range.lowerBound == offset }, "step \(step) at \(offset)")
                #expect(index.ending(at: offset) == wrappers.filter { $0.range.upperBound == offset }, "step \(step) at \(offset)")
            }
        }
    }

    /// A style whose edge falls inside a piece written whole (code here, as an image or a link's source would be) takes
    /// in all of it, edges in two pieces included, as does one wholly inside a piece.
    @Test(arguments: [
        // Opening inside the code.
        ([InlineSpan(1..<4, .code(backticks: 1)), InlineSpan(2..<5, .strong(.asterisk))], "a**`b c`d**"),
        // Closing inside it.
        ([InlineSpan(1..<4, .code(backticks: 1)), InlineSpan(0..<2, .strong(.asterisk))], "**a`b c`**d"),
        // Both edges, each inside one of two code spans.
        ([InlineSpan(0..<2, .code(backticks: 1)), InlineSpan(3..<5, .code(backticks: 1)), InlineSpan(1..<4, .emphasis(.asterisk))], "*`ab` `cd`*"),
        ([InlineSpan(0..<5, .code(backticks: 1)), InlineSpan(1..<3, .strong(.asterisk))], "**`ab cd`**")
    ])
    func aStyleEdgeInsideAPieceWrittenWholeMovesOutToItsEdge(_ spans: [InlineSpan], _ written: String) {
        let content = InlineContent(text: "ab cd", spans: spans)
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() == written)
    }

    /// Emphasis right before a footnote's marker, which stands for itself, closes there: `_a_[^1]`, the `_` closing
    /// before the `[` as before any punctuation.
    @Test(arguments: [Delimiter.underscore, .asterisk])
    func emphasisRightBeforeAMarkerClosesThere(_ delimiter: Delimiter) {
        var document = MarkdownParser.parse(SourceBuffer("x\n\n[^1]: N.\n"))
        let spans = [InlineSpan(0..<1, .emphasis(delimiter)), InlineSpan(1..<2, .footnoteReference(label: "1"))]
        let content = InlineContent(text: "a\u{FFFC}", spans: spans)
        document.replaceContent(at: 0, with: .inline(content))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(String(utf8: saved.bytes).hasPrefix(delimiter == .underscore ? "_a_[^1]\n" : "*a*[^1]\n"))
    }

    /// Touching runs joined (`joiningTouchingRuns`) nest with the other styles over the same text the same way every
    /// time, so saving the same content twice writes the same bytes: taken in a dictionary's order, which changes from
    /// one dictionary to the next, the nesting did too.
    @Test
    func joinedRunsNestTheSameWayEveryTime() {
        let content = InlineContent(text: "ab", spans: [
            InlineSpan(0..<1, .emphasis(.underscore)), InlineSpan(1..<2, .emphasis(.underscore)),
            InlineSpan(0..<2, .strong(.asterisk)), InlineSpan(0..<2, .strikethrough(.tilde(count: 2)))
        ])
        // Strong, then emphasis, then strikethrough, outermost first: the order of their kinds. (Each of the six orders
        // writes other bytes; the dictionary's order changed from one process to the next, so the old loop passed this
        // only by chance, about one run in six.)
        #expect(InlineSerializer(content: content, context: .paragraph, safe: false).markdown() == "**_~~ab~~_**")
    }

    /// A line deleted from between two line breaks leaves one: the second, starting a line holding nothing, isn't
    /// written as a blank line, which would end the paragraph, nor are a run's spaces kept before it.
    @Test(arguments: [("a\nb\nc\n", "a\nc\n"), ("a \nb \nc\n", "a \nc\n"), ("a\\\nb\nc\n", "a\\\nc\n"), ("a  \nb\nc\n", "a  \nc\n")])
    func aLineDeletedBetweenBreaksLeavesOne(_ markdown: String, _ saved: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let edited = document.replaceText(in: 2..<3, ofLeaf: 0, with: "")
        #expect(edited)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == saved)
        #expect(!serialized.isReparsed)
    }

    /// A run whose source a style now starts inside, or ends inside, is written afresh: written whole, it would take the
    /// style's delimiter out to its edge.
    @Test
    func aRunAStyleReachesIntoIsWrittenAfresh() throws {
        let parsed = MarkdownParser.parse(SourceBuffer("**b**\n"))
        let strong = try #require(parsed.content(at: 0).asInline.spans.first?.style)
        let origins = [InlineOrigin(displayRange: 0..<2, source: "ab"), InlineOrigin(displayRange: 2..<5, source: " cd")]
        for span in [1..<4, 0..<4] {
            let content = InlineContent(text: "ab cd", spans: [InlineSpan(span, strong)], origins: origins)
            let written = InlineSerializer(content: content, context: .paragraph, safe: false).markdown()
            var expected = Array("ab cd")
            expected.insert(contentsOf: "**", at: span.upperBound)
            expected.insert(contentsOf: "**", at: span.lowerBound)
            #expect(written == String(expected), "\(span)")
        }
    }

    /// Saving's second try writes afresh the punctuation at the ends of runs no style reaches into, and leaves a run a
    /// style covers as it was.
    @Test
    func aSecondTryTrimsOnlyUnstyledRuns() throws {
        let parsed = MarkdownParser.parse(SourceBuffer("**b**\n"))
        let strong = try #require(parsed.content(at: 0).asInline.spans.first?.style)
        let origin = InlineOrigin(displayRange: 0..<3, source: "<a>")
        let plain = InlineContent(text: "<a>", spans: [], origins: [origin])
        let trimmed = Writer.trimmingPunctuation(.inline(plain), atBlockEnds: true)
        #expect(trimmed?.asInline.origins == [InlineOrigin(displayRange: 1..<2, source: "a")])
        let styled = InlineContent(text: "<a>", spans: [InlineSpan(1..<2, strong)], origins: [origin])
        #expect(Writer.trimmingPunctuation(.inline(styled), atBlockEnds: true) == nil)
    }
}
