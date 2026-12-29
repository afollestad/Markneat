import Foundation

/// The inline text of the block or cell being read: whitespace collapsed as HTML collapses it, with style spans over it.
struct InlineBuffer {
    private var units: [UInt16] = []
    private var spans: [InlineSpan] = []
    /// Where the breaks are that line endings in the text made.
    private(set) var keptBreaks: Set<Int> = []

    var length: Int { units.count }

    /// Appends `text` with each run of whitespace one space, and none at the start of a line. `keepingLines` makes each line
    /// ending a hard break.
    mutating func appendCollapsed(_ text: String, keepingLines: Bool = false) {
        for unit in text.utf16 {
            if keepingLines, unit == 0x0A || unit == 0x0D {
                appendBreak(kept: true)
            } else if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0x0C {
                if let last = units.last, last != 0x20, last != 0x2028 {
                    units.append(0x20)
                }
            } else {
                units.append(unit)
            }
        }
    }

    /// A hard break, unless nothing's written yet on this line. `kept`: a line ending in the text made it.
    mutating func appendBreak(kept: Bool = false) {
        guard let last = units.last, last != 0x2028 else {
            return
        }
        if last == 0x20 {
            units.removeLast()
        }
        if kept {
            keptBreaks.insert(units.count)
        }
        spans.append(InlineSpan(units.count..<(units.count + 1), .hardBreak(.backslash)))
        units.append(0x2028)
    }

    mutating func appendImage(_ image: ImageSpec) {
        spans.append(InlineSpan(units.count..<(units.count + 1), .image(image)))
        units.append(0xFFFC)
    }

    mutating func appendFootnoteReference(_ label: String) {
        spans.append(InlineSpan(units.count..<(units.count + 1), .footnoteReference(label: label)))
        units.append(0xFFFC)
    }

    /// `style` over the text from `start`, when there is any.
    mutating func addSpan(_ style: InlineStyle, from start: Int) {
        guard start < units.count else {
            return
        }
        spans.append(InlineSpan(start..<units.count, style))
    }

    /// The text read so far, trimmed, as content (`nil` when there's none), and an empty buffer for what comes next. A
    /// cell is one line, so its breaks become spaces. Code ends before an image, footnote marker or line break in it and
    /// starts again after, as a browser shows them; left inside, its stand-in character would be saved as code text. It
    /// also breaks where a link starts or ends inside it, so the link goes around the code after it rather than inside,
    /// where Markdown can't write it. Other styles inside code go: Markdown can't write them there.
    mutating func finish(asCell: Bool) -> InlineContent? {
        defer { self = InlineBuffer() }
        if asCell {
            spans.removeAll { if case .hardBreak = $0.style { true } else { false } }
            units = units.map { $0 == 0x2028 ? 0x20 : $0 }
        }
        while let last = units.last, last == 0x20 || last == 0x2028 {
            units.removeLast()
        }
        guard !units.isEmpty else {
            return nil
        }
        let length = units.count
        let clamped = Self.joiningTouchingCode(spans.compactMap { span -> InlineSpan? in
            let range = span.range.clamped(to: 0..<length)
            return range.isEmpty ? nil : InlineSpan(range, span.style)
        })
        let standIns = clamped.compactMap { span -> Int? in
            switch span.style {
            case .image, .footnoteReference, .hardBreak:
                span.range.lowerBound
            default:
                nil
            }
        }.sorted()
        let linkEdges = Set(clamped.flatMap { span -> [Int] in
            if case .link = span.style {
                return [span.range.lowerBound, span.range.upperBound]
            }
            return []
        }).sorted()
        let split = clamped.flatMap { span -> [InlineSpan] in
            guard case .code = span.style else {
                return [span]
            }
            return Self.pieces(of: span.range, around: standIns, cutAt: linkEdges).map { InlineSpan($0, span.style) }
        }
        let codes = CodeRanges(split)
        let kept = split.filter { span in
            if case .code = span.style {
                return true
            }
            // Bold code is Markdown (`**`code`**`); bold over part of it isn't, nor is a link from inside it out over an
            // image, which saving would stretch over all of it.
            return !codes.arePartlyUnder(span.range)
        }
        return InlineContent(text: String(decoding: units, as: UTF16.self), spans: kept.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    /// `range` less the one-unit runs at `offsets` (sorted), as the non-empty runs between them, also parted at `edges`
    /// (sorted).
    private static func pieces(of range: Range<Int>, around offsets: [Int], cutAt edges: [Int]) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var start = range.lowerBound
        for offset in offsets[offsets.firstIndex(atOrPast: start)...].prefix(while: range.contains) {
            if start < offset {
                pieces.append(start..<offset)
            }
            start = offset + 1
        }
        if start < range.upperBound {
            pieces.append(start..<range.upperBound)
        }
        return pieces.flatMap { piece in
            var parts: [Range<Int>] = []
            var start = piece.lowerBound
            for cut in edges[edges.firstIndex(atOrPast: start + 1)...].prefix(while: { $0 < piece.upperBound }) {
                parts.append(start..<cut)
                start = cut
            }
            parts.append(start..<piece.upperBound)
            return parts
        }
    }

    /// `spans` with code that touches code joined into one run where the same other spans cover both sides, as a browser
    /// shows them: written apart, their backticks would meet as one longer run, which reads as neither. Under two spans
    /// of one style (`<b><code>a</code></b><b><code>b</code></b>`) they stay apart, since each would cover only part of
    /// the joined code, which Markdown can't write.
    private static func joiningTouchingCode(_ spans: [InlineSpan]) -> [InlineSpan] {
        func isCode(_ span: InlineSpan) -> Bool {
            if case .code = span.style {
                return true
            }
            return false
        }
        let codes = spans.filter(isCode)
        // A style only partly over code goes (`finish`), so it doesn't keep code apart. (A link stays, but code is cut at
        // its edges after.)
        let ranges = CodeRanges(codes)
        let edges = Set(spans.lazy.filter { !isCode($0) && !ranges.arePartlyUnder($0.range) }.flatMap { [$0.range.lowerBound, $0.range.upperBound] })
        var joined: [InlineSpan] = []
        for span in codes.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if let last = joined.last, last.range.upperBound == span.range.lowerBound, case .code(let left) = last.style,
               case .code(let right) = span.style, !edges.contains(span.range.lowerBound) {
                joined[joined.count - 1] = InlineSpan(last.range.lowerBound..<span.range.upperBound, .code(backticks: max(left, right)))
            } else {
                joined.append(span)
            }
        }
        return spans.filter { !isCode($0) } + joined
    }
}

/// Where the code among some spans lies, searched for each of the others: a line may hold thousands of both.
private struct CodeRanges {
    private let starts: [Int]
    /// The furthest end of the ranges up to each.
    private var ends: [Int] = []

    init(_ spans: [InlineSpan]) {
        let ranges = spans.filter { if case .code = $0.style { true } else { false } }.map(\.range).sorted { $0.lowerBound < $1.lowerBound }
        starts = ranges.map(\.lowerBound)
        for range in ranges {
            ends.append(max(ends.last ?? 0, range.upperBound))
        }
    }

    /// Whether any code runs over an end of `range`.
    func arePartlyUnder(_ range: Range<Int>) -> Bool {
        [range.lowerBound, range.upperBound].contains { edge in
            let before = starts.firstIndex(atOrPast: edge)
            return before > 0 && ends[before - 1] > edge
        }
    }
}

private extension [Int] {
    /// The index of the first of these, in order, that's `value` or more.
    func firstIndex(atOrPast value: Int) -> Int {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low + high) / 2
            (low, high) = self[middle] < value ? (middle + 1, high) : (low, middle)
        }
        return low
    }
}
