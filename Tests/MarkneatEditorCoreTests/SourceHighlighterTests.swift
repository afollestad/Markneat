import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditorCore

/// The line states source mode keeps from below an edit (`SourceHighlighter.Tail`), built from what was known before it:
/// the states scanned down past it, an earlier edit's tail, or both.
@MainActor
struct SourceHighlighterTests {
    typealias Change = MarkdownLineLexer.StateChange

    /// Over runs of edits, each tail holds exactly what was known before its edit, at the same places in the text before
    /// it: the scanned states as far as they reach, then the earlier tail's where the two meet in step, or the earlier
    /// tail's alone. That holds however the scanned states and the earlier tail disagree elsewhere, with tails of
    /// thousands of states held in segments of earlier arrays, and the scanned states left above each edit still read as
    /// before.
    @Test
    func aTailKeepsWhatWasKnownPastAnEdit() {
        var generator = SeededGenerator(seed: 0x7A11)
        var counts = Chain.Counts()
        for chain in 0..<2_500 {
            var model = Chain(large: chain % 6 == 0, using: &generator)
            for step in 0..<Int.random(in: 1...4, using: &generator) {
                model.step("chain \(chain) step \(step)", counts: &counts, using: &generator)
            }
        }
        #expect(counts.built > 3_000)
        #expect(counts.joined > 150)
        #expect(counts.segmented > 30)
    }

    /// Small segments next to each other join into one, each change kept where its own offset puts it; a large one stays
    /// apart, read in place.
    @Test
    func smallSegmentsJoinWhereTheirOffsetsPutThem() {
        let large = (0..<200).map { Change(start: $0 * 10, state: $0.isMultiple(of: 2) ? .normal : .frontMatter) }
        let tail = SourceHighlighter.Tail(
            [
                SourceHighlighter.TailSegment(large, offset: 0),
                SourceHighlighter.TailSegment([Change(start: 0, state: .normal), Change(start: 5, state: .frontMatter)], offset: 2_000),
                SourceHighlighter.TailSegment([Change(start: 0, state: .normal)], offset: 2_010)
            ],
            from: 1,
            knownTo: 2_100
        )
        #expect(tail.segments.count == 2)
        let expected: [(Int, MarkdownLineLexer.State)] = [
            (1_995, .frontMatter), (2_000, .normal), (2_004, .normal), (2_005, .frontMatter), (2_010, .normal)
        ]
        for (place, state) in expected {
            #expect(tail.state(at: place) == state, "at \(place)")
        }
        var listed: [Int] = []
        tail.forEachChange(after: 1_985) { listed.append($0.start) }
        #expect(listed == [1_990, 2_000, 2_005, 2_010])
    }
}

/// One run of edits: the scanned states and tail a highlighter would hold, and the states its tail should hold.
@MainActor
private struct Chain {
    typealias Change = MarkdownLineLexer.StateChange

    static let states: [MarkdownLineLexer.State] = [.normal, .frontMatter]

    struct Counts {
        var built = 0
        var joined = 0
        var segmented = 0
    }

    /// A tail's changes, from the state carried into its edit's end, where they are now, and where they're known.
    struct Expected {
        var changes: [Change]
        var from: Int
        var knownTo: Int
    }

    var length: Int
    var prefix: [Change]
    var scannedTo: Int
    var tail: SourceHighlighter.Tail?
    /// What `tail` should hold: its changes, from the state carried into its edit's end, where they are now.
    var expected: Expected?
    let large: Bool

    init(large: Bool, using generator: inout SeededGenerator) {
        self.large = large
        length = large ? Int.random(in: 2_000...20_000, using: &generator) : Int.random(in: 20...200, using: &generator)
        prefix = [Change(start: 0, state: Self.states[Int.random(in: 0..<2, using: &generator)])]
        scannedTo = 0
    }

    static func last(of changes: [Change], atOrAbove location: Int) -> MarkdownLineLexer.State? {
        changes.last { $0.start <= location }?.state
    }

    /// Scans on (states read down, as coloring records them, without coming back into step), then makes an edit, and
    /// checks the tail it leaves.
    mutating func step(_ name: String, counts: inout Counts, using generator: inout SeededGenerator) {
        let reach = Int.random(in: scannedTo...length, using: &generator)
        let starts = (0..<Int.random(in: 0...(large ? 600 : 12), using: &generator)).map { _ in
            Int.random(in: scannedTo...max(reach, scannedTo), using: &generator)
        }
        for start in Set(starts).sorted() where start > scannedTo && start <= reach {
            prefix.append(Change(start: start, state: Self.states[Int.random(in: 0..<2, using: &generator)]))
        }
        scannedTo = reach
        let location = Int.random(in: 0...length, using: &generator)
        let removed = Int.random(in: 0...min(20, length - location), using: &generator)
        let inserted = Int.random(in: 0...20, using: &generator)
        let (delta, oldEnd, end) = (inserted - removed, location + removed, location + inserted)
        var changes = prefix
        let built = SourceHighlighter.tail(
            past: NSRange(location: location, length: inserted), changeInLength: delta, changes: &changes, scannedTo: scannedTo, tail: tail
        )
        let next = expectedTail(oldEnd: oldEnd, end: end, delta: delta)
        #expect(built?.from == next?.from && built?.knownTo == next?.knownTo, "\(name)")
        if let built, let next {
            check(built, against: next, name: name, using: &generator)
            counts.built += 1
            counts.joined += scannedTo > oldEnd && next.knownTo > scannedTo + delta ? 1 : 0
            counts.segmented += built.segments.count > 2 ? 1 : 0
        }
        // The highlighter keeps the states down to the line above the edit's.
        let lineStart = Int.random(in: max(location - 30, 0)...location, using: &generator)
        let keptChanges = Array(changes.prefix { $0.start <= lineStart })
        #expect(keptChanges == prefix.prefix { $0.start <= lineStart }, "\(name) above")
        (prefix, scannedTo, tail, expected, length) = (keptChanges, min(scannedTo, lineStart), built, next, length + delta)
    }

    /// What the tail after an edit from `oldEnd` (`end` now) holds, by the rules spelled out plainly over whole arrays.
    func expectedTail(oldEnd: Int, end: Int, delta: Int) -> Expected? {
        func moved(_ changes: some Sequence<Change>) -> [Change] {
            changes.map { Change(start: $0.start + delta, state: $0.state) }
        }
        if scannedTo > oldEnd {
            let carried = Change(start: end, state: Self.last(of: prefix, atOrAbove: oldEnd) ?? .normal)
            let scanned = moved(prefix.filter { $0.start > oldEnd })
            guard let expected, expected.from <= scannedTo, expected.knownTo > scannedTo,
                  Self.last(of: expected.changes, atOrAbove: scannedTo) == prefix.last?.state else {
                return Expected(changes: [carried] + scanned, from: end + 1, knownTo: scannedTo + delta)
            }
            let rest = moved(expected.changes.filter { $0.start > scannedTo })
            return Expected(changes: [carried] + scanned + rest, from: end + 1, knownTo: expected.knownTo + delta)
        }
        guard let expected else {
            return nil
        }
        if oldEnd < expected.from {
            return Expected(changes: moved(expected.changes), from: expected.from + delta, knownTo: expected.knownTo + delta)
        }
        guard expected.knownTo > oldEnd else {
            return nil
        }
        let carried = Change(start: end, state: Self.last(of: expected.changes, atOrAbove: oldEnd) ?? .normal)
        return Expected(changes: [carried] + moved(expected.changes.filter { $0.start > oldEnd }), from: end + 1, knownTo: expected.knownTo + delta)
    }

    /// `tail` holds `next`'s states at each of its changes, around them, and at random places, and lists its changes in
    /// order, as `next` has them.
    func check(_ tail: SourceHighlighter.Tail, against next: Expected, name: String, using generator: inout SeededGenerator) {
        let around = next.changes.flatMap { [$0.start - 1, $0.start, $0.start + 1] }
        let random = (0..<20).map { _ in Int.random(in: next.from...max(next.from, next.knownTo), using: &generator) }
        for place in around + random where place >= next.from && place <= next.knownTo {
            #expect(tail.state(at: place) == Self.last(of: next.changes, atOrAbove: place), "\(name) at \(place)")
        }
        var listed: [Change] = []
        tail.forEachChange(after: next.from) { listed.append($0) }
        #expect(listed.map(\.start) == listed.map(\.start).sorted(), "\(name) out of order")
        for change in listed where change.start <= next.knownTo {
            #expect(Self.last(of: next.changes, atOrAbove: change.start) == change.state, "\(name) lists \(change.start)")
        }
    }
}
