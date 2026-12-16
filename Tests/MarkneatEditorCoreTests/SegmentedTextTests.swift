import Foundation
import Testing

@testable import MarkneatEditorCore

struct SegmentedTextTests {
    private static func code(_ lines: Int, prefix: String = "line") -> String {
        (0..<lines).map { "\(prefix) \($0)" }.joined(separator: "\n")
    }

    /// `text` with UTF-16 `range` replaced by `string`, and the segments that follows into.
    private static func edit(
        _ segments: SegmentedText,
        _ text: String,
        _ range: Range<Int>,
        _ string: String,
        typedIn: Int? = nil
    ) -> (String, SegmentChange) {
        let edited = (text as NSString).replacingCharacters(in: NSRange(location: range.lowerBound, length: range.count), with: string)
        return (edited, segments.following(replacing: range, with: (string as NSString).length, in: edited, typedIn: typedIn))
    }

    /// The segments show all of `text`, each where it says it starts, and none empty.
    private static func expectShows(_ segments: SegmentedText, _ text: String, lines: Bool) {
        let shown = (0..<segments.segmentCount).map(segments.segment)
        #expect(shown.joined(separator: lines ? "\n" : "") == text)
        #expect(segments.utf16Count == (text as NSString).length)
        for index in 0..<segments.segmentCount {
            #expect(segments.shownUTF16Count(ofSegment: index) == (shown[index] as NSString).length)
            let start = segments.utf16Offset(ofSegment: index)
            #expect((text as NSString).substring(with: NSRange(location: start, length: (shown[index] as NSString).length)) == shown[index])
            #expect(segments.segmentCount == 1 || !shown[index].isEmpty || (lines && index < segments.segmentCount - 1))
        }
    }

    /// Segments outside the change show what they did.
    private static func expectKept(_ old: SegmentedText, _ change: SegmentChange) {
        let new = change.text
        #expect(change.old.lowerBound == change.new.lowerBound)
        #expect(old.segmentCount - change.old.upperBound == new.segmentCount - change.new.upperBound)
        for index in 0..<change.old.lowerBound {
            #expect(new.segment(index) == old.segment(index))
        }
        for index in change.old.upperBound..<old.segmentCount {
            #expect(new.segment(index - change.old.upperBound + change.new.upperBound) == old.segment(index))
        }
    }

    @Test
    func typingInASegmentChangesItAlone() {
        let text = Self.code(1_000)
        let segments = SegmentedText(text)
        #expect(segments.segmentCount == 3)
        let offset = segments.utf16Offset(ofSegment: 1) + 7
        let (edited, change) = Self.edit(segments, text, offset..<offset, "x", typedIn: 1)
        #expect(change.old == 1..<2 && change.new == 1..<2)
        Self.expectShows(change.text, edited, lines: true)
        Self.expectKept(segments, change)
    }

    @Test
    func returnAtASegmentsEndGrowsItAndReturnAtTheNextsStartGrowsThat() {
        let text = Self.code(1_000)
        let segments = SegmentedText(text)
        let end = segments.utf16Offset(ofSegment: 1) - 1
        let (atEnd, endChange) = Self.edit(segments, text, end..<end, "\n", typedIn: 0)
        #expect(endChange.old == 0..<1 && endChange.new == 0..<1)
        #expect(endChange.text.segment(0).hasSuffix("line 399\n"))
        Self.expectShows(endChange.text, atEnd, lines: true)
        Self.expectKept(segments, endChange)

        let start = segments.utf16Offset(ofSegment: 1)
        let (atStart, startChange) = Self.edit(segments, text, start..<start, "\n", typedIn: 1)
        #expect(startChange.old == 1..<2 && startChange.new == 1..<2)
        #expect(startChange.text.segment(1).hasPrefix("\nline 400"))
        Self.expectShows(startChange.text, atStart, lines: true)
        Self.expectKept(segments, startChange)
    }

    @Test
    func deletingTheBreakBetweenTwoSegmentsJoinsThem() {
        let text = Self.code(1_000)
        let segments = SegmentedText(text)
        let start = segments.utf16Offset(ofSegment: 1)
        let (edited, change) = Self.edit(segments, text, (start - 1)..<start, "")
        #expect(change.text.segmentCount == 2)
        #expect(change.old == 0..<2 && change.new == 0..<1)
        #expect(change.text.segment(0).contains("line 399line 400"))
        Self.expectShows(change.text, edited, lines: true)
        Self.expectKept(segments, change)
    }

    @Test
    func aPasteGrowingASegmentPastTwiceItsLinesSplitsIt() {
        let text = Self.code(1_000)
        let segments = SegmentedText(text)
        let offset = segments.utf16Offset(ofSegment: 1)
        let (edited, change) = Self.edit(segments, text, offset..<offset, Self.code(1_000, prefix: "pasted") + "\n", typedIn: 1)
        #expect(change.old == 1..<2 && change.new == 1..<5)
        Self.expectShows(change.text, edited, lines: true)
        Self.expectKept(segments, change)
        for index in change.new {
            #expect(change.text.segment(index).split(separator: "\n", omittingEmptySubsequences: false).count <= 2 * BlockRenderer.segmentLines)
        }
    }

    @Test(arguments: [0, 1])
    func anInsertionWhereParagraphSegmentsMeetGoesIntoTheOneTypedIn(typedIn: Int) {
        let text = (0..<3_000).map { "w\($0)" }.joined(separator: " ")
        let segments = SegmentedText(text, length: 4_096)
        let boundary = segments.utf16Offset(ofSegment: 1)
        #expect(segments.segment(at: boundary, upstream: true) == 0 && segments.segment(at: boundary) == 1)
        let (edited, change) = Self.edit(segments, text, boundary..<boundary, "Z", typedIn: typedIn)
        #expect(change.old == typedIn..<(typedIn + 1) && change.new == change.old)
        #expect(typedIn == 0 ? change.text.segment(0).hasSuffix("Z") : change.text.segment(1).hasPrefix("Z"))
        Self.expectShows(change.text, edited, lines: false)
        Self.expectKept(segments, change)
    }

    @Test
    func aParagraphSegmentDeletedWholeGoes() {
        let text = (0..<3_000).map { "w\($0)" }.joined(separator: " ")
        let segments = SegmentedText(text, length: 4_096)
        let range = segments.utf16Offset(ofSegment: 1)..<segments.utf16Offset(ofSegment: 2)
        let (edited, change) = Self.edit(segments, text, range, "")
        #expect(change.text.segmentCount == segments.segmentCount - 1)
        Self.expectShows(change.text, edited, lines: false)
        Self.expectKept(segments, change)
    }

    @Test
    func aParagraphWithNoASCIISplitsBetweenCharacters() {
        let text = String(repeating: "日本語の文章", count: 2_000)
        let segments = SegmentedText(text, length: 4_096)
        #expect(segments.segmentCount > 1)
        Self.expectShows(segments, text, lines: false)
    }

    /// Random edits, some across segments, in text with characters of every UTF-8 and UTF-16 width.
    @Test(arguments: [false, true])
    func randomEditsKeepEverySegmentInPlace(lines: Bool) {
        var seed: UInt64 = lines ? 7 : 11
        func random(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(bound, 1)))
        }
        let words = ["a", "é", "日本", "😀", "line", "\n", " "]
        var text = (0..<4_000).map { "\(words[$0 % words.count])\($0)" }.joined(separator: lines ? "\n" : " ")
        var segments = lines ? SegmentedText(text) : SegmentedText(text, length: 1_024)
        for _ in 0..<200 {
            let length = (text as NSString).length
            var lower = random(length + 1)
            var upper = min(lower + [0, 0, 1, 5, 3_000][random(5)], length)
            // Whole characters, as a view's edits are.
            let units = text as NSString
            lower = units.rangeOfComposedCharacterSequence(at: min(lower, max(length - 1, 0))).location
            upper = upper >= length ? length : NSMaxRange(units.rangeOfComposedCharacterSequence(at: upper)) == upper
                ? upper : units.rangeOfComposedCharacterSequence(at: upper).location
            upper = max(upper, lower)
            let string = String(repeating: words[random(words.count)], count: [1, 1, 2, 700][random(4)])
            let typedIn = random(2) == 0 ? nil : segments.segment(at: lower, upstream: random(2) == 0)
            let (edited, change) = Self.edit(segments, text, lower..<upper, string, typedIn: typedIn)
            Self.expectShows(change.text, edited, lines: lines)
            Self.expectKept(segments, change)
            text = edited
            segments = change.text
        }
    }
}
