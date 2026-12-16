import Foundation

/// A large block's text and where each of the segments it shows as starts, rather than an array of its lines, which for
/// a 100 MB block would cost millions of allocations before the first paint. Split afresh, boundaries are found from the
/// text's start: a preview cut inside the block (`MarkdownParser.preview(of:)`) splits as the whole file's does up to its
/// last segment, so the view keeps its place as one replaces the other. An edit moves them instead
/// (`following(replacing:with:in:typedIn:)`), so typing changes the segment typed in and no other.
nonisolated package final class SegmentedText: Sendable {
    private let text: String
    /// Each segment's start, then the text's end, in UTF-8 bytes and in UTF-16 units.
    private let utf8Starts: [Int]
    private let utf16Starts: [Int]
    /// About how many UTF-8 bytes a segment of a paragraph's display text holds; `nil` for segments of
    /// `BlockRenderer.segmentLines` lines, which end at line breaks no segment shows (it'd be a blank last line).
    private let length: Int?

    /// `text` in segments of `BlockRenderer.segmentLines` lines.
    package convenience init(_ text: String) {
        var text = text
        // Read as bytes, a large block's line breaks are found in a pass over its memory.
        text.makeContiguousUTF8()
        let count = text.utf8.count
        let (starts, end) = Self.splits(text, from: (0, 0), to: count, length: nil)
        self.init(text: text, utf8Starts: [0] + starts.map(\.utf8) + [count], utf16Starts: [0] + starts.map(\.utf16) + [end], length: nil)
    }

    /// `text` in segments of about `length` UTF-8 bytes each, each ending after a space or line break where one comes
    /// soon after (an ASCII byte otherwise), so no word or character is cut in two between views.
    package convenience init(_ text: String, length: Int) {
        var text = text
        text.makeContiguousUTF8()
        let count = text.utf8.count
        let (starts, end) = Self.splits(text, from: (0, 0), to: count, length: length)
        self.init(text: text, utf8Starts: [0] + starts.map(\.utf8) + [count], utf16Starts: [0] + starts.map(\.utf16) + [end], length: length)
    }

    private init(text: String, utf8Starts: [Int], utf16Starts: [Int], length: Int?) {
        self.text = text
        self.utf8Starts = utf8Starts
        self.utf16Starts = utf16Starts
        self.length = length
    }

    package var segmentCount: Int {
        utf8Starts.count - 1
    }

    /// The text's length in UTF-16 units.
    package var utf16Count: Int {
        utf16Starts[segmentCount]
    }

    /// Where segment `index` starts in the text, in UTF-16 units.
    package func utf16Offset(ofSegment index: Int) -> Int {
        utf16Starts[min(max(index, 0), segmentCount)]
    }

    /// Segment `index`'s text, without the line break that ends it and starts the next; the last keeps a final line
    /// break, which is a blank last line.
    package func segment(_ index: Int) -> String {
        guard index >= 0, index < segmentCount else {
            return ""
        }
        let utf8 = text.utf8
        let end = utf8Starts[index + 1] - (hidesBreak(after: index) ? 1 : 0)
        return String(text[utf8.index(utf8.startIndex, offsetBy: utf8Starts[index])..<utf8.index(utf8.startIndex, offsetBy: end)])
    }

    /// How long segment `index`'s text is as it shows, in UTF-16 units.
    package func shownUTF16Count(ofSegment index: Int) -> Int {
        guard index >= 0, index < segmentCount else {
            return 0
        }
        return utf16Starts[index + 1] - utf16Starts[index] - (hidesBreak(after: index) ? 1 : 0)
    }

    /// The segment showing UTF-16 offset `offset`: where one segment's end is the next one's start (a paragraph's), the
    /// one before when `upstream`. A segment of lines shows none of the line break after it, which counts as its end.
    package func segment(at offset: Int, upstream: Bool = false) -> Int {
        // Halved: a 100 MB block shows in thousands of segments.
        var low = 0
        var high = segmentCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if utf16Starts[middle] <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        if upstream, length != nil, low > 0, utf16Starts[low] == offset {
            return low - 1
        }
        return low
    }

    /// Whether segment `index` ends in a line break it doesn't show, the next one starting past it.
    private func hidesBreak(after index: Int) -> Bool {
        length == nil && index < segmentCount - 1
    }
}

// MARK: - Edits

/// What an edit did to a block's segments: they're now `text`'s, and its segments `new` (changed, or new) took the
/// place of `old`; the others show what they did.
nonisolated package struct SegmentChange {
    package let text: SegmentedText
    package let old: Range<Int>
    package let new: Range<Int>
}

nonisolated extension SegmentedText {
    /// The segments of `newText`, which is this text with UTF-16 `range` replaced by `replacementLength` units: each
    /// boundary before the edit stays, each after it moves by as much as the text did, and one inside it goes, joining
    /// the segments around it. A segment the edit left empty goes; one grown past twice a segment's worth splits again,
    /// from its own start. An insertion where a paragraph's segment ends goes into the one typed in (`typedIn`, a
    /// segment of this text), else the one after.
    package func following(
        replacing range: Range<Int>,
        with replacementLength: Int,
        in newText: String,
        typedIn: Int? = nil
    ) -> SegmentChange {
        var newText = newText
        newText.makeContiguousUTF8()
        let lower8 = utf8Offset(ofUTF16: range.lowerBound)
        let upper8 = utf8Offset(ofUTF16: range.upperBound)
        let delta8 = Self.utf8Offset(in: newText, from: (lower8, range.lowerBound), advancing: replacementLength) - upper8
        let starts = movedStarts(replacing: range, delta: (delta8, replacementLength - range.count), in: newText, typedIn: typedIn)
        // The segments before and after the edit that show what they did, the last never among those before (a segment
        // that comes to be last shows its final line break) and the first never among those after (nor its top).
        let newCount = starts.count - 1
        var before = 0
        while before < segmentCount - 1, before < newCount - 1, utf8Starts[before + 1] == starts[before + 1].utf8,
              utf8Starts[before + 1] <= lower8 {
            before += 1
        }
        var after = 0
        while segmentCount - 1 - after > before, newCount - 1 - after > before {
            let old = segmentCount - 1 - after
            let new = newCount - 1 - after
            guard utf8Starts[old] >= upper8, utf8Starts[old] + delta8 == starts[new].utf8,
                  utf8Starts[old + 1] + delta8 == starts[new + 1].utf8 else {
                break
            }
            after += 1
        }
        var resplit: [(utf8: Int, utf16: Int)] = Array(starts[...before])
        for segment in before..<(newCount - after) {
            if oversized(newText, from: starts[segment].utf8, to: starts[segment + 1].utf8) {
                resplit += Self.splits(newText, from: starts[segment], to: starts[segment + 1].utf8, length: length).starts
            }
            resplit.append(starts[segment + 1])
        }
        let changedEnd = resplit.count - 1
        resplit += starts[(newCount - after + 1)...]
        let text = SegmentedText(text: newText, utf8Starts: resplit.map(\.utf8), utf16Starts: resplit.map(\.utf16), length: length)
        return SegmentChange(text: text, old: before..<(segmentCount - after), new: before..<changedEnd)
    }

    /// Where the segments of `newText` start, then its end, as `following(replacing:with:in:typedIn:)` moves them past
    /// an edit of `range` that moved the text after it by `delta`, before any splits again.
    private func movedStarts(
        replacing range: Range<Int>,
        delta: (utf8: Int, utf16: Int),
        in newText: String,
        typedIn: Int?
    ) -> [(utf8: Int, utf16: Int)] {
        let utf8 = newText.utf8
        var starts: [(utf8: Int, utf16: Int)] = [(0, 0)]
        for index in 1..<max(segmentCount, 1) {
            let utf16 = utf16Starts[index]
            let stays: Bool
            if utf16 < range.lowerBound || (utf16 == range.lowerBound && !range.isEmpty) {
                stays = true
            } else if utf16 > range.upperBound || utf16 == range.upperBound && !range.isEmpty {
                stays = false
            } else if range.isEmpty {
                stays = typedIn != index - 1
            } else {
                continue
            }
            let start = stays ? (utf8: utf8Starts[index], utf16: utf16) : (utf8: utf8Starts[index] + delta.utf8, utf16: utf16 + delta.utf16)
            // A segment of lines starts past a line break; none is empty, nor starts at the text's end.
            guard start.utf8 > starts[starts.count - 1].utf8, start.utf8 < utf8.count,
                  length != nil || utf8[utf8.index(utf8.startIndex, offsetBy: start.utf8 - 1)] == 10 else {
                continue
            }
            starts.append(start)
        }
        starts.append((utf8.count, utf16Count + delta.utf16))
        return starts
    }

    /// The UTF-16 range of this text that `newText` replaced, and how long its replacement is, found from the text the
    /// two share at each end; `nil` where they're the same. Where the text around an edit repeats, the edit may be found
    /// elsewhere in the repeat than it was made, which only a view keeping its own text would notice.
    package func change(to newText: String) -> (range: Range<Int>, length: Int)? {
        var newText = newText
        newText.makeContiguousUTF8()
        let found = text.utf8.withContiguousStorageIfAvailable { old in
            newText.utf8.withContiguousStorageIfAvailable { new -> (prefix: Int, suffix: Int)? in
                guard old.count != new.count || memcmp(old.baseAddress, new.baseAddress, old.count) != 0 else {
                    return nil
                }
                let shorter = min(old.count, new.count)
                var prefix = 0
                while prefix < shorter, old[prefix] == new[prefix] {
                    prefix += 1
                }
                var suffix = 0
                while suffix < shorter - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
                    suffix += 1
                }
                // Whole characters: neither end inside one's bytes.
                while prefix > 0, prefix < old.count, old[prefix] & 0xC0 == 0x80 {
                    prefix -= 1
                }
                while suffix > 0, old[old.count - suffix] & 0xC0 == 0x80 {
                    suffix -= 1
                }
                return (prefix, suffix)
            }
        }
        guard let ends = found.flatMap(\.self).flatMap(\.self) else {
            return nil
        }
        let lower = utf16Offset(ofUTF8: ends.prefix)
        let upper = utf16Offset(ofUTF8: utf8Starts[segmentCount] - ends.suffix)
        let newEnd = newText.utf8.count - ends.suffix
        let utf8 = newText.utf8
        let replaced = newText[utf8.index(utf8.startIndex, offsetBy: ends.prefix)..<utf8.index(utf8.startIndex, offsetBy: newEnd)]
        return (lower..<upper, replaced.utf16.count)
    }

    /// UTF-8 offset `offset` of this text in UTF-16 units, counted from the start of the segment holding it.
    private func utf16Offset(ofUTF8 offset: Int) -> Int {
        var low = 0
        var high = segmentCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if utf8Starts[middle] <= offset {
                low = middle
            } else {
                high = middle - 1
            }
        }
        let utf8 = text.utf8
        let start = utf8.index(utf8.startIndex, offsetBy: utf8Starts[low])
        return utf16Starts[low] + text[start..<utf8.index(utf8.startIndex, offsetBy: offset)].utf16.count
    }

    /// Whether `text` from UTF-8 offset `start` to `end` holds more than twice a segment's worth.
    private func oversized(_ text: String, from start: Int, to end: Int) -> Bool {
        if let length {
            return end - start > 2 * length
        }
        let utf8 = text.utf8
        var lines = 0
        for byte in utf8[utf8.index(utf8.startIndex, offsetBy: start)..<utf8.index(utf8.startIndex, offsetBy: end)] where byte == 10 {
            lines += 1
            if lines > 2 * BlockRenderer.segmentLines {
                return true
            }
        }
        return false
    }

    /// UTF-16 offset `offset` of this text in UTF-8 bytes, counted from the start of the segment holding it.
    private func utf8Offset(ofUTF16 offset: Int) -> Int {
        let segment = segment(at: offset)
        return Self.utf8Offset(in: text, from: (utf8Starts[segment], utf16Starts[segment]), advancing: offset - utf16Starts[segment])
    }

    /// The UTF-8 offset `units` UTF-16 units past `start` in `text`.
    private static func utf8Offset(in text: String, from start: (utf8: Int, utf16: Int), advancing units: Int) -> Int {
        let utf8 = text.utf8
        let from = utf8.index(utf8.startIndex, offsetBy: start.utf8)
        return utf8.distance(from: utf8.startIndex, to: text.utf16.index(from, offsetBy: units))
    }

    /// Where the segments of `text` after the one starting at `start` start, up to UTF-8 offset `end`, and `end` in
    /// UTF-16 units: every `BlockRenderer.segmentLines` lines, or about every `length` bytes.
    private static func splits(
        _ text: String,
        from start: (utf8: Int, utf16: Int),
        to end: Int,
        length: Int?
    ) -> (starts: [(utf8: Int, utf16: Int)], end: Int) {
        let split = text.utf8.withContiguousStorageIfAvailable { (bytes: UnsafeBufferPointer<UInt8>) -> ([(utf8: Int, utf16: Int)], Int) in
            var starts: [(utf8: Int, utf16: Int)] = []
            var utf16 = start.utf16
            var counted = start.utf8
            // UTF-16 units from where the count is to `offset`: one per scalar, two past the basic plane.
            func count(to offset: Int) {
                for byte in bytes[counted..<offset] where byte & 0xC0 != 0x80 {
                    utf16 += byte >= 0xF0 ? 2 : 1
                }
                counted = offset
            }
            if let length {
                var position = start.utf8
                while end - position > length + length / 4 {
                    let target = position + length
                    let window = target..<(target + length / 4)
                    let cut = window.first { bytes[$0] == 32 || bytes[$0] == 10 }.map { $0 + 1 }
                        ?? window.first { bytes[$0] < 0x80 }
                        ?? (target..<end).first { bytes[$0] & 0xC0 != 0x80 }
                        ?? end
                    count(to: cut)
                    starts.append((cut, utf16))
                    position = cut
                }
            } else {
                var lines = 0
                for offset in start.utf8..<end where bytes[offset] == 10 {
                    lines += 1
                    if lines.isMultiple(of: BlockRenderer.segmentLines), offset + 1 < end {
                        count(to: offset + 1)
                        starts.append((offset + 1, utf16))
                    }
                }
            }
            count(to: end)
            return (starts, utf16)
        }
        // Never taken: every text here was made contiguous first.
        return split ?? ([], start.utf16)
    }
}
