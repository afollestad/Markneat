import Foundation
import Synchronization

/// A document's display text as one string, as find searches it and VoiceOver reads it: each leaf's `PlainTextProjection`
/// followed by a line break, so no match runs from one block into the next.
///
/// Offsets come from the leaves' summaries through the B-tree, so mapping one costs O(log n) and nothing is joined up
/// front. A snapshot of a document is a value, so this reads it safely off the main actor.
public struct DocumentText: Sendable {
    public let document: MarkdownDocument
    /// Where a leaf too long to read for every query keeps its text, for the queries that follow on this version of the
    /// document (`LeafTextCache`).
    let cache: LeafTextCache?

    public init(_ document: MarkdownDocument, cache: LeafTextCache? = nil) {
        self.document = document
        self.cache = cache
    }

    /// The whole string's length in UTF-16 units: every leaf's text and the break after it.
    public var length: Int {
        document.leaves.summary.displayLength + document.leaves.count
    }

    /// Where leaf `index`'s text starts.
    public func start(ofLeaf index: Int) -> Int {
        document.leaves.prefixSummary(upTo: index).displayLength + index
    }

    /// The leaf whose text, or the break after it, holds `offset`, and where that text starts; `nil` past the end.
    public func leaf(containing offset: Int) -> (index: Int, start: Int)? {
        guard offset >= 0 else {
            return nil
        }
        let found = document.leaves.firstIndex { total, count in total.displayLength + count > offset }
        return found.map { ($0.index, $0.prefix.displayLength + $0.index) }
    }

    /// Leaf `index`'s text, exactly as long as its summary says, so the offsets of every leaf after it hold. (A leaf
    /// the parser measured differently from how it now reads would otherwise shift every match after it.)
    public func text(ofLeaf index: Int) -> String {
        let text = document.displayText(at: index)
        let units = Array(text.utf16)
        let length = document.leaves[index].summary.displayLength
        if units.count == length {
            return text
        }
        if units.count > length {
            return String(decoding: units[..<length], as: UTF16.self)
        }
        return text + String(repeating: " ", count: length - units.count)
    }

    /// Leaf `index`'s text as UTF-16 units, exactly as long as its summary says (`text(ofLeaf:)`); a long leaf's comes
    /// from the cache, when there is one.
    public func units(ofLeaf index: Int) -> [UInt16] {
        let read = {
            var units = Array(document.displayText(at: index).utf16)
            let length = document.leaves[index].summary.displayLength
            if units.count > length {
                units.removeLast(units.count - length)
            } else if units.count < length {
                units += repeatElement(0x20, count: length - units.count)
            }
            return units
        }
        guard let cache, document.leaves[index].summary.displayLength >= LeafTextCache.threshold else {
            return read()
        }
        return cache.units(ofLeaf: index, reading: read)
    }

    /// `offset` as a place in a leaf; the break after a leaf's text is its end.
    public func position(at offset: Int) -> DocumentPosition? {
        guard let (index, start) = leaf(containing: offset) else {
            return nil
        }
        return DocumentPosition(index: index, offset: min(offset - start, document.leaves[index].summary.displayLength))
    }

    public func offset(of position: DocumentPosition) -> Int {
        start(ofLeaf: position.index) + position.offset
    }

    /// The text from `range.lowerBound` to `range.upperBound`, breaks between leaves included; clamped to the string.
    public func string(in range: Range<Int>) -> String {
        let lower = max(range.lowerBound, 0)
        let upper = min(range.upperBound, length)
        guard lower < upper, var (index, start) = leaf(containing: lower) else {
            return ""
        }
        var units: [UInt16] = []
        units.reserveCapacity(upper - lower)
        while start < upper, index < document.leaves.count {
            let text = self.units(ofLeaf: index)
            let head = min(max(lower - start, 0), text.count)
            let tail = min(upper - start, text.count)
            units.append(contentsOf: text[head..<tail])
            if upper > start + text.count {
                units.append(0x0A)
            }
            start += text.count + 1
            index += 1
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: - Lines

    /// How many lines the string holds: each leaf's text is one line, plus one for each break in it (`LeafSummary.breaks`:
    /// a code block's line feed, a hard break). A wrapped paragraph is one: the rendered view adds the lines its mounted
    /// blocks wrap onto, the only ones laid out (`Sources/MarkneatEditor/Accessibility/BlockListView+AccessibilityLines.swift`).
    public var lineCount: Int {
        document.leaves.summary.breaks + document.leaves.count
    }

    /// The line leaf `index`'s text starts.
    public func firstLine(ofLeaf index: Int) -> Int {
        document.leaves.prefixSummary(upTo: index).breaks + index
    }

    /// The line holding `offset`, where a break ends the line it's on; the string's end is on its last line.
    public func line(containing offset: Int) -> Int? {
        guard length > 0, offset >= 0, let (index, start) = leaf(containing: min(offset, length - 1)) else {
            return nil
        }
        let local = min(offset, length - 1) - start
        // The breaks before it, found by halving: a 100 MB code block has millions.
        let breaks = breakOffsets(ofLeaf: index)
        var low = 0
        var high = breaks.count
        while low < high {
            let middle = (low + high) / 2
            if breaks[middle] < local {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return firstLine(ofLeaf: index) + low
    }

    /// Line `line`'s range, its ending break included (the break after a leaf's text ends its last line).
    public func range(ofLine line: Int) -> Range<Int>? {
        guard line >= 0, let found = document.leaves.firstIndex(whereAccumulated: { total, count in total.breaks + count > line }) else {
            return nil
        }
        let index = found.index
        let within = line - (found.prefix.breaks + index)
        let breaks = breakOffsets(ofLeaf: index)
        let start = start(ofLeaf: index)
        let lower = within == 0 ? 0 : breaks[within - 1] + 1
        let upper = within < breaks.count ? breaks[within] + 1 : document.leaves[index].summary.displayLength + 1
        return (start + lower)..<(start + upper)
    }

    /// Where leaf `index`'s text breaks lines: exactly as many offsets as its summary counts breaks, so every leaf has
    /// the lines the line numbers before it were counted with. A summary the parser estimated can count other breaks than
    /// the text has; then its first breaks count, or its end stands in for the missing ones. A long leaf's are found once
    /// and kept with its text, when there's a cache.
    func breakOffsets(ofLeaf index: Int) -> [Int] {
        let count = document.leaves[index].summary.breaks
        guard count > 0 else {
            return []
        }
        guard let cache, document.leaves[index].summary.displayLength >= LeafTextCache.threshold else {
            return findBreakOffsets(ofLeaf: index, count: count)
        }
        return cache.breakOffsets(ofLeaf: index) {
            findBreakOffsets(ofLeaf: index, count: count)
        }
    }

    private func findBreakOffsets(ofLeaf index: Int, count: Int) -> [Int] {
        var offsets: [Int] = []
        offsets.reserveCapacity(count)
        for (offset, unit) in units(ofLeaf: index).enumerated() where unit == 0x0A || unit == 0x2028 {
            offsets.append(offset)
            if offsets.count == count {
                return offsets
            }
        }
        let end = document.leaves[index].summary.displayLength
        offsets.append(contentsOf: repeatElement(max(end - 1, 0), count: count - offsets.count))
        return offsets
    }
}

/// The text of the last two long leaves a `DocumentText` read, with where their lines break, kept for the queries that
/// follow one another (VoiceOver reads line after line): reading a 100 MB code block's text takes a few hundred
/// milliseconds each time, and finding its lines tens more. Two, so a query across where one long leaf ends and the next
/// starts, or reading back and forth there, reads each once. Its leaves are named by index, so whoever keeps one empties
/// it as their document changes (`removeAll()`). A selection's word count keeps its own
/// (`DocumentOutline.wordCount(of:from:to:cache:)`): its text isn't cut to the leaf's summary as `DocumentText`'s is,
/// and has HTML shown as written blanked, which find and VoiceOver must read.
public final class LeafTextCache: Sendable {
    /// Leaves at least this long, in UTF-16 units, are kept.
    public static let threshold = 32_768
    /// How many leaves are kept: the ones read last.
    static let capacity = 2

    private struct Entry {
        let index: Int
        let units: [UInt16]
        var breakOffsets: [Int]?
    }

    /// The last read first.
    private let entries = Mutex<[Entry]>([])

    public init() {}

    public func removeAll() {
        entries.withLock { $0 = [] }
    }

    func units(ofLeaf index: Int, reading: () -> [UInt16]) -> [UInt16] {
        if let units = entries.withLock({ Self.touch(index, in: &$0)?.units }) {
            return units
        }
        let units = reading()
        entries.withLock { entries in
            if Self.touch(index, in: &entries) == nil {
                entries.insert(Entry(index: index, units: units), at: 0)
                entries.removeLast(max(entries.count - Self.capacity, 0))
            }
        }
        return units
    }

    /// Leaf `index`'s break offsets, found by `finding` (which reads its text through this cache) the first time.
    func breakOffsets(ofLeaf index: Int, finding: () -> [Int]) -> [Int] {
        if let offsets = entries.withLock({ Self.touch(index, in: &$0)?.breakOffsets }) {
            return offsets
        }
        let offsets = finding()
        entries.withLock { entries in
            if let position = entries.firstIndex(where: { $0.index == index }) {
                entries[position].breakOffsets = offsets
            }
        }
        return offsets
    }

    /// Leaf `index`'s entry, moved to the front as the last read.
    private static func touch(_ index: Int, in entries: inout [Entry]) -> Entry? {
        guard let position = entries.firstIndex(where: { $0.index == index }) else {
            return nil
        }
        let entry = entries.remove(at: position)
        entries.insert(entry, at: 0)
        return entry
    }
}
