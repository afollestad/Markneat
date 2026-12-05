import Foundation

/// A marker going back to its `[^label]` text, or that text becoming a marker (`InlineContent.followingFootnotes`).
struct MarkerChange {
    let range: Range<Int>
    let label: String
    let toMarker: Bool
}

extension InlineContent {
    /// This content with `changes` (in order, none overlapping) made, each as `replacing(_:with:)` would make it: a
    /// marker's text written `[^label]`, a text's marker spanned. In one pass, where a block naming a note many times
    /// would otherwise copy its text once for each; one at a time where `replacing` does more than that pass can: an
    /// autolink to follow, or a style over part of a change.
    func making(_ changes: [MarkerChange]) -> InlineContent {
        guard !changes.isEmpty else {
            return self
        }
        let shifts = Shifts(changes)
        guard !spans.contains(where: { span in
            if case .link(let link) = span.style, link.form == .autolink {
                return true
            }
            return shifts.cutsAcross(span.range)
        }) else {
            return makingOneAtATime(changes)
        }
        let units = Array(text.utf16)
        var output: [UInt16] = []
        output.reserveCapacity(units.count + changes.count * 4)
        var markers: [InlineSpan] = []
        var cursor = 0
        for change in changes {
            output.append(contentsOf: units[cursor..<change.range.lowerBound])
            if change.toMarker {
                markers.append(InlineSpan(output.count..<(output.count + 1), .footnoteReference(label: change.label)))
                output.append(0xFFFC)
            } else {
                output.append(contentsOf: InlineSerializer.footnoteReference(change.label).utf16)
            }
            cursor = change.range.upperBound
        }
        output.append(contentsOf: units[cursor...])
        let spans = spans.compactMap { span -> InlineSpan? in
            // A style over a change stretches over what replaces it; a one-character run (a marker) goes with it.
            guard span.style.stretches || !shifts.holdsChange(span.range) else {
                return nil
            }
            return InlineSpan(shifts.moved(span.range.lowerBound)..<shifts.moved(span.range.upperBound), span.style)
        }
        let origins = origins.compactMap { origin -> InlineOrigin? in
            // Its source no longer reads as the text where a change touches it.
            guard !shifts.overlaps(origin.displayRange) else {
                return nil
            }
            let lower = shifts.moved(origin.displayRange.lowerBound)
            return InlineOrigin(displayRange: lower..<(lower + origin.displayRange.count), source: origin.source)
        }
        return InlineContent(
            text: String(decoding: output, as: UTF16.self),
            spans: (spans + markers).sorted { $0.range.lowerBound < $1.range.lowerBound },
            origins: origins
        )
    }

    private func makingOneAtATime(_ changes: [MarkerChange]) -> InlineContent {
        var content = self
        for change in changes.reversed() {
            if change.toMarker {
                content = content.replacing(change.range, with: "\u{FFFC}")
                content.spans.append(InlineSpan(change.range.lowerBound..<(change.range.lowerBound + 1), .footnoteReference(label: change.label)))
            } else {
                content = content.replacing(change.range, with: InlineSerializer.footnoteReference(change.label))
            }
        }
        content.spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        return content
    }
}

extension LeafContent {
    /// Whether this content may name one of footnote `keys`: a marker naming one, or text holding a `[^` and, where it's
    /// ASCII, `words` (theirs, `LabelWords`). Cheap enough to ask of every edited leaf at each keystroke in a note's
    /// label, where reading its `[^label]` texts would go through the whole of a long one.
    func mayNameFootnote(_ keys: Set<String>, words: LabelWords?) -> Bool {
        switch self {
        case .inline(let inline):
            inline.mayNameFootnote(keys, words: words)
        case .cells(let cells):
            cells.contains { $0.mayNameFootnote(keys, words: words) }
        default:
            false
        }
    }
}

private extension InlineContent {
    func mayNameFootnote(_ keys: Set<String>, words: LabelWords?) -> Bool {
        let marks = spans.contains { span in
            if case .footnoteReference(let label) = span.style {
                return keys.contains(ReferenceTable.footnoteKey(for: label))
            }
            return false
        }
        guard !marks else {
            return true
        }
        var text = text
        return text.withUTF8 { bytes in
            MarkdownDocument.holdsFootnoteOpener(bytes) && (!ByteScan(bytes).isPlainASCII || words?.mayBeNamed(in: bytes) ?? true)
        }
    }
}

/// Where offsets of a text move once marker changes (in order, none overlapping) are made: past the growth of those
/// wholly before them.
private struct Shifts {
    private let ranges: [Range<Int>]
    /// The growth of the changes up to and including each one.
    private let growth: [Int]

    init(_ changes: [MarkerChange]) {
        ranges = changes.map(\.range)
        var total = 0
        growth = changes.map { change in
            total += (change.toMarker ? 1 : InlineSerializer.footnoteReference(change.label).utf16.count) - change.range.count
            return total
        }
    }

    /// `offset` once the changes are made.
    func moved(_ offset: Int) -> Int {
        let before = firstEnding(after: offset)
        return offset + (before == 0 ? 0 : growth[before - 1])
    }

    /// Whether an end of `range` falls inside a change.
    func cutsAcross(_ range: Range<Int>) -> Bool {
        [range.lowerBound, range.upperBound].contains { offset in
            let next = firstEnding(after: offset)
            return next < ranges.count && ranges[next].lowerBound < offset
        }
    }

    /// Whether `range` (no end inside a change) holds one whole.
    func holdsChange(_ range: Range<Int>) -> Bool {
        let next = firstEnding(after: range.lowerBound)
        return next < ranges.count && ranges[next].upperBound <= range.upperBound
    }

    /// Whether a change touches `range`, as `InlineContent.replacing(_:with:)` drops an origin.
    func overlaps(_ range: Range<Int>) -> Bool {
        let next = firstEnding(after: range.lowerBound)
        return next < ranges.count && ranges[next].lowerBound < range.upperBound
    }

    /// The index of the first change ending past `offset`: the count of those ending by it.
    private func firstEnding(after offset: Int) -> Int {
        var (low, high) = (0, ranges.count)
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
