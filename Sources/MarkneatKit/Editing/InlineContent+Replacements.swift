import Foundation

/// Replace All in a long paragraph: made one at a time, each replacement copies the text and every span and origin,
/// minutes over 50,000 matches in a 10 MB paragraph. Those that reach no autolink change each span and origin by itself,
/// so they're made together, in one pass, each span and origin taking only the replacements that touch it. One that
/// reaches an autolink reads the text around it, so it's made in turn, in a piece of the paragraph no wider than the
/// blanks around it, which its autolink can't read past.
extension InlineContent {
    /// `replacing(_:with:)` for each of `edits`, none overlapping, the last first, each counted in the text before any
    /// is made.
    func replacing(_ edits: [(range: Range<Int>, string: String)]) -> InlineContent {
        // A keystroke: sorting the autolinks would cost it more than it saves.
        guard edits.count > 1 else {
            return edits.first.map { replacing($0.range, with: $0.string) } ?? self
        }
        let autolinks = Autolinks(self)
        guard edits.contains(where: { autolinks.reached(by: $0.range, reach: reach(before: $0.range.lowerBound)) }) else {
            return replacingTogether(edits.reversed())
        }
        guard zip(spans, spans.dropFirst()).allSatisfy({ $0.range.lowerBound <= $1.range.lowerBound }) else {
            return replacingInTurn(edits)
        }
        return replacingInPieces(edits.reversed())
    }

    /// `replacing(_:)`, made together but for each edit that reaches an autolink, which is made by itself, in turn.
    private func replacingInTurn(_ edits: [(range: Range<Int>, string: String)]) -> InlineContent {
        var result = self
        var autolinks = Autolinks(result)
        var together: [(range: Range<Int>, string: String)] = []
        for edit in edits {
            // The text before an edit is as it was until it's made, and what the edits after it change lies past it.
            if !autolinks.reached(by: edit.range, reach: result.reach(before: edit.range.lowerBound)) {
                together.append(edit)
                continue
            }
            result = result.replacingTogether(together.reversed()).replacing(edit.range, with: edit.string)
            together = []
            autolinks = Autolinks(result)
        }
        return result.replacingTogether(together.reversed())
    }

    /// `edits`, in order, made in turn (`replacingInTurn(_:)`) in pieces of this content cut after a blank between two
    /// of them that no span runs over: there, neither a replacement's autolinks nor its spans reach the other piece.
    private func replacingInPieces(_ edits: [(range: Range<Int>, string: String)]) -> InlineContent {
        let units = Array(text.utf16)
        let spanned = Spanned(spans.map(\.range))
        var cuts = [0]
        for (edit, next) in zip(edits, edits.dropFirst()) {
            var cut = edit.range.upperBound + 1
            while cut <= next.range.lowerBound, !Self.isBlank(units[cut - 1]) || spanned.runs(over: cut) {
                cut += 1
            }
            if cut <= next.range.lowerBound {
                cuts.append(cut)
            }
        }
        cuts.append(units.count)
        var text = ""
        var spans: [InlineSpan] = []
        var (span, origin, edit, offset) = (0, 0, 0, 0)
        for (start, end) in zip(cuts, cuts.dropFirst()) {
            // The last piece takes what's at the very end too.
            let bound = end == units.count ? Int.max : end
            var piece = InlineContent(text: String(decoding: units[start..<end], as: UTF16.self))
            while span < self.spans.count, self.spans[span].range.lowerBound < bound {
                piece.spans.append(InlineSpan(Self.moved(self.spans[span].range, by: -start), self.spans[span].style))
                span += 1
            }
            // Only to say whether an autolink is written bare, which only one inside the piece can.
            while origin < self.origins.count, case let next = self.origins[origin], next.displayRange.lowerBound < bound {
                if next.displayRange.upperBound <= end {
                    piece.origins.append(InlineOrigin(displayRange: Self.moved(next.displayRange, by: -start), source: next.source))
                }
                origin += 1
            }
            var pieceEdits: [(range: Range<Int>, string: String)] = []
            while edit < edits.count, edits[edit].range.lowerBound < bound {
                pieceEdits.append((Self.moved(edits[edit].range, by: -start), edits[edit].string))
                edit += 1
            }
            let replaced = piece.replacingInTurn(pieceEdits.reversed())
            spans += replaced.spans.map { InlineSpan(Self.moved($0.range, by: offset), $0.style) }
            text += replaced.text
            offset += replaced.length
        }
        return InlineContent(text: text, spans: spans, origins: origins(after: edits))
    }

    /// `replacing(_:with:)` for each of `edits`, in order, none reaching an autolink: each span goes through the edits
    /// that touch it, the last first, then shifts past those before it.
    private func replacingTogether(_ edits: [(range: Range<Int>, string: String)]) -> InlineContent {
        guard !edits.isEmpty else {
            return self
        }
        let shifts = Shifts(edits)
        var spans: [InlineSpan] = []
        spans.reserveCapacity(self.spans.count)
        for var span in self.spans {
            let (before, last) = shifts.touching(span.range)
            var kept = true
            for number in stride(from: last, through: before, by: -1) where kept && span.range.upperBound > edits[number].range.lowerBound {
                let (range, count) = (edits[number].range, edits[number].string.utf16.count)
                if let changed = Self.span(span, after: range, becomes: count, delta: count - range.count) {
                    span = changed
                } else {
                    kept = false
                }
            }
            if kept {
                span.range = Self.moved(span.range, by: shifts.shift(past: before))
                spans.append(span)
            }
        }
        return InlineContent(text: text.replacingUTF16(edits), spans: spans, origins: origins(after: edits))
    }

    /// The origins once `edits`, in order, are made: one an edit touches no longer reads as its text.
    private func origins(after edits: [(range: Range<Int>, string: String)]) -> [InlineOrigin] {
        let shifts = Shifts(edits)
        return origins.compactMap { origin in
            let (before, last) = shifts.touching(origin.displayRange)
            guard last < before else {
                return nil
            }
            return InlineOrigin(displayRange: Self.moved(origin.displayRange, by: shifts.shift(past: before)), source: origin.source)
        }
    }

    private static func moved(_ range: Range<Int>, by offset: Int) -> Range<Int> {
        (range.lowerBound + offset)..<(range.upperBound + offset)
    }
}

/// Edits in order, with how far each moves the text after it, and every one before it.
private struct Shifts {
    private let ranges: [Range<Int>]
    private let shifts: [Int]

    init(_ edits: [(range: Range<Int>, string: String)]) {
        ranges = edits.map(\.range)
        var total = 0
        shifts = edits.map { edit in
            total += edit.string.utf16.count - edit.range.count
            return total
        }
    }

    /// The edits `range` can touch, past those that end by its start (`before` of them) and up to the last that starts
    /// before its end.
    func touching(_ range: Range<Int>) -> (before: Int, last: Int) {
        let before = count(of: ranges) { $0.upperBound <= range.lowerBound }
        return (before, count(of: ranges) { $0.lowerBound < range.upperBound } - 1)
    }

    func shift(past before: Int) -> Int {
        before == 0 ? 0 : shifts[before - 1]
    }
}

/// Ranges by where they start, with the furthest end of any starting there or before.
private struct Spanned {
    private let starts: [Int]
    private let furthest: [Int]

    init(_ ranges: [Range<Int>]) {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        starts = sorted.map(\.lowerBound)
        var end = Int.min
        furthest = sorted.map { range in
            end = max(end, range.upperBound)
            return end
        }
    }

    /// Whether one starts at or before `upper` and ends at or past `lower`.
    func any(startingBy upper: Int, endingFrom lower: Int) -> Bool {
        let started = count(of: starts) { $0 <= upper }
        return started > 0 && furthest[started - 1] >= lower
    }

    /// Whether one runs over `offset`, starting before it and ending after it.
    func runs(over offset: Int) -> Bool {
        any(startingBy: offset - 1, endingFrom: offset + 1)
    }
}

/// A content's autolinks.
private struct Autolinks {
    private let spanned: Spanned

    init(_ content: InlineContent) {
        spanned = Spanned(content.spans.compactMap { span in
            if case .link(let link) = span.style, link.form == .autolink {
                return span.range
            }
            return nil
        })
    }

    /// Whether replacing `range` could change an autolink, or have one follow it (`followingAutolinks(typed:replacing:)`):
    /// one starts by its end and ends at or past `reach`, the start of the punctuation before it (`reach(before:)`).
    func reached(by range: Range<Int>, reach: Int) -> Bool {
        spanned.any(startingBy: range.upperBound, endingFrom: reach)
    }
}

/// How many of `sorted`, from the start, satisfy `holds`, which holds for a run of them from the start.
private func count<Element>(of sorted: [Element], while holds: (Element) -> Bool) -> Int {
    var (low, high) = (0, sorted.count)
    while low < high {
        let middle = (low + high) / 2
        if holds(sorted[middle]) {
            low = middle + 1
        } else {
            high = middle
        }
    }
    return low
}
