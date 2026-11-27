import Foundation
import Testing

@testable import MarkneatKit

struct LineMergeTests {
    @Test(arguments: [
        // Different lines changed: both kept.
        ("a\nb\nc\n", "A\nb\nc\n", "a\nb\nC\n", "A\nb\nC\n"),
        // One side added at the end, the other at the start.
        ("a\nb\n", "a\nb\nend\n", "start\na\nb\n", "start\na\nb\nend\n"),
        // Both made the same change.
        ("a\nb\n", "a\nB\n", "a\nB\n", "a\nB\n"),
        // One side deleted a line, the other edited elsewhere.
        ("a\nb\nc\nd\n", "a\nc\nd\n", "a\nb\nc\nD\n", "a\nc\nD\n"),
        // Only one side changed.
        ("a\n", "a\n", "z\n", "z\n"),
        ("a\n", "z\n", "a\n", "z\n"),
        // A last line without a line ending.
        ("a\nb\nc", "A\nb\nc", "a\nb\nc!", "A\nb\nc!"),
        // From nothing, with no change on one side.
        ("", "", "new\n", "new\n"),
        // CRLF lines.
        ("a\r\nb\r\nc\r\n", "A\r\nb\r\nc\r\n", "a\r\nb\r\nC\r\n", "A\r\nb\r\nC\r\n")
    ])
    func mergesChangesThatDontOverlap(_ base: String, _ ours: String, _ theirs: String, _ merged: String) {
        #expect(LineMerge.merge(base: base, ours: ours, theirs: theirs) == merged)
    }

    @Test(arguments: [
        ("a\nb\nc\n", "a\nX\nc\n", "a\nY\nc\n"),
        // Inserted different lines at one place.
        ("a\nb\n", "a\nX\nb\n", "a\nY\nb\n"),
        // One edited a line the other deleted.
        ("a\nb\nc\n", "a\nB\nc\n", "a\nc\n"),
        // Changes to adjacent lines, which diff3 can't tell apart.
        ("a\nb", "A\nb", "a\nb!"),
        // Both added different text to an empty base.
        ("", "one\n", "two\n")
    ])
    func refusesChangesThatOverlap(_ base: String, _ ours: String, _ theirs: String) {
        #expect(LineMerge.merge(base: base, ours: ours, theirs: theirs) == nil)
    }

    @Test
    func mergesLongTextsWithChangesFarApart() {
        let lines = (0..<5_000).map { "line \($0)\n" }
        let base = lines.joined()
        var ours = lines
        ours[10] = "ours\n"
        var theirs = lines
        theirs[4_900] = "theirs\n"
        theirs.insert("added\n", at: 2_500)
        var expected = ours
        expected[4_900] = "theirs\n"
        expected.insert("added\n", at: 2_500)

        #expect(LineMerge.merge(base: base, ours: ours.joined(), theirs: theirs.joined()) == expected.joined())
    }

    @Test
    func givesUpOnVersionsTooFarApart() {
        let base = (0..<3_000).map { "a\($0)\n" }.joined()
        let ours = (0..<3_000).map { "b\($0)\n" }.joined()
        let theirs = (0..<3_000).map { "c\($0)\n" }.joined()

        #expect(LineMerge.merge(base: base, ours: ours, theirs: theirs) == nil)
    }

    @Test
    func countsTheLinesDroppedAndAdded() {
        func difference(_ old: String, _ new: String) -> Int? {
            LineMerge.difference(LineMerge.lines(of: old), LineMerge.lines(of: new))
        }
        #expect(difference("a\nb\nc\n", "a\nx\nc\nd\n") == 3)
        #expect(difference("a\nb\n", "a\nb\n") == 0)
        #expect(difference(String(repeating: "a\n", count: LineMerge.maximumDifference), "") == LineMerge.maximumDifference)
        #expect(difference(String(repeating: "a\n", count: LineMerge.maximumDifference + 1), "") == nil)
    }
}
