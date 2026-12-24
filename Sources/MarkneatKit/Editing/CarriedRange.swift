import Foundation

/// Where a range of a text is in a later version of it, in UTF-16 units: past what an edit put in at it. A selection goes
/// on only with its text untouched: otherwise a caret, so nothing else is replaced.
package enum CarriedRange {
    /// `range` of `old` in `new`, as one edit made it.
    package static func carry(_ range: Range<Int>, from old: ArraySlice<UInt16>, to new: ArraySlice<UInt16>) -> Range<Int> {
        let (first, last) = (range.lowerBound, range.upperBound)
        let (alikeBefore, alikeAfter) = alike(old, new)
        let longer = new.count - old.count
        if old.count - first <= alikeAfter {
            return first + longer..<last + longer
        }
        if last < alikeBefore || (first < last && last == alikeBefore) {
            return range
        }
        let end = old.count - last <= alikeAfter ? last + longer : max(alikeBefore, new.count - alikeAfter)
        return end..<end
    }

    /// `range` of `old`, a file's text, in `new`, wherever else in the file edits were made: its lines are found first.
    package static func carry(_ range: NSRange, fromFile old: String, to new: String) -> NSRange {
        let lines = LinePairs(old: Array(old.utf16), new: Array(new.utf16))
        let (first, last) = (min(range.location, lines.old.count), min(NSMaxRange(range), lines.old.count))
        let (firstLine, lastLine) = (lines.oldLine(at: first), lines.oldLine(at: last))
        guard let bottom = lines.newLine(for: lastLine) else {
            return NSRange(location: lines.placeOfGone(lastLine), length: 0)
        }
        let top = firstLine == lastLine ? bottom : lines.newLine(for: firstLine)
        let (start, oldTop, newTop) = if let top, top <= bottom { (first, firstLine, top) } else { (last, lastLine, bottom) }
        let oldText = lines.old[lines.oldLines[oldTop].startIndex..<lines.oldLines[lastLine].endIndex]
        let newText = lines.new[lines.newLines[newTop].startIndex..<lines.newLines[bottom].endIndex]
        let carried = carry(start - oldText.startIndex..<last - oldText.startIndex, from: oldText, to: newText)
        return NSRange(location: newText.startIndex + carried.lowerBound, length: carried.count)
    }

    /// How many units `old` and `new` both start with, and both end with.
    fileprivate static func alike(_ old: ArraySlice<UInt16>, _ new: ArraySlice<UInt16>) -> (before: Int, after: Int) {
        (zip(old, new).prefix { $0 == $1 }.count, zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count)
    }
}

/// Two versions of a file's text, and which line of one became which of the other.
private struct LinePairs {
    let old: [UInt16]
    let new: [UInt16]
    let oldLines: [ArraySlice<UInt16>]
    let newLines: [ArraySlice<UInt16>]
    /// The unchanged lines, as `plain` tells them; none when there are too many changes to tell (`LineMerge.maximumDifference`).
    private let matches: [Int: Int]

    init(old: [UInt16], new: [UInt16]) {
        (self.old, self.new) = (old, new)
        oldLines = old.split(separator: ASCII.newline, omittingEmptySubsequences: false)
        newLines = new.split(separator: ASCII.newline, omittingEmptySubsequences: false)
        matches = LineMerge.matches(ofLines: oldLines.map(Self.plain), newLines.map(Self.plain)) ?? [:]
    }

    func oldLine(at offset: Int) -> Int {
        oldLines.firstIndex { offset <= $0.endIndex } ?? 0
    }

    /// The new line `line` became: itself, even moved past others, or, of those changed where it was, the one most like it.
    /// `nil` when none is half like it: it's gone.
    func newLine(for line: Int) -> Int? {
        let text = Self.plain(oldLines[line])[...]
        let hasWords = text.contains { ASCII.isLetter($0) || ASCII.isDigit($0) || $0 > 0x7F }
        // A blank line or an empty item reads the same as any other: it goes with the line above it.
        if !hasWords, line > 0, let above = newLine(for: line - 1), above + 1 < newLines.count, Self.plain(newLines[above + 1])[...] == text {
            return above + 1
        }
        if let match = matches[line] {
            return match
        }
        if hasWords {
            // The search keeps one of two lines that changed places.
            let matched = Set(matches.values)
            if let moved = newLines.indices.first(where: { !matched.contains($0) && Self.plain(newLines[$0])[...] == text }) {
                return moved
            }
        }
        var best: Int?
        var mostAlike = 0
        for index in changed(around: line) {
            let candidate = Self.plain(newLines[index])[...]
            let (before, after) = CarriedRange.alike(text, candidate)
            let alike = min(before + after, text.count, candidate.count)
            if alike > mostAlike, alike * 2 >= text.count {
                (best, mostAlike) = (index, alike)
            }
        }
        return best
    }

    /// Where `line`, gone, was: on a blank line there, as a fence or divider beside it takes no images; or after what's there
    /// in its place, or before what follows.
    func placeOfGone(_ line: Int) -> Int {
        let lines = changed(around: line)
        let beside = lines.isEmpty ? lines.lowerBound - 1 : lines.upperBound
        if newLines.indices.contains(beside), newLines[beside].allSatisfy({ ASCII.isBlank($0) || $0 == ASCII.carriageReturn }) {
            return newLines[beside].startIndex
        }
        guard lines.isEmpty else {
            return newLines[lines.upperBound - 1].endIndex
        }
        return lines.lowerBound < newLines.count ? newLines[lines.lowerBound].startIndex : new.count
    }

    /// `line` without an ordered item's number or a task's check, which change down a whole list at once.
    private static func plain(_ line: ArraySlice<UInt16>) -> [UInt16] {
        var plain = Array(line)
        let marker = plain.drop { ASCII.isBlank($0) || $0 == ASCII.greaterThan }
            .prefix { !ASCII.isBlank($0) && $0 != ASCII.carriageReturn }
        // Digits to its end only: "2.12. Run" isn't "1.12. Run" renumbered.
        if [ASCII.dot, ASCII.rightParen].contains(marker.last), marker.dropLast().allSatisfy(ASCII.isDigit) {
            plain.removeSubrange(marker.dropLast().indices)
        }
        if let box = plain.firstIndex(of: ASCII.leftBracket), plain[box...].starts(with: [ASCII.leftBracket, ASCII.lowercaseX, ASCII.rightBracket]) {
            plain[box + 1] = ASCII.space
        }
        return plain
    }

    /// The new lines between the unchanged ones nearest `line`, a changed one.
    private func changed(around line: Int) -> Range<Int> {
        let above = oldLines[..<line].indices.last { matches[$0] != nil }.flatMap { matches[$0] }
        let below = oldLines[(line + 1)...].indices.first { matches[$0] != nil }.flatMap { matches[$0] }
        return (above.map { $0 + 1 } ?? 0)..<(below ?? newLines.count)
    }
}
