import Foundation

/// The inline text of the block or cell being read: whitespace collapsed as HTML collapses it, with style spans over it.
struct InlineBuffer {
    private var units: [UInt16] = []
    private var spans: [InlineSpan] = []

    var length: Int { units.count }

    /// Appends `text` with each run of whitespace one space, and none at the start of a line.
    mutating func appendCollapsed(_ text: String) {
        for unit in text.utf16 {
            if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0x0C {
                if let last = units.last, last != 0x20, last != 0x2028 {
                    units.append(0x20)
                }
            } else {
                units.append(unit)
            }
        }
    }

    /// A hard break, unless nothing's written yet on this line.
    mutating func appendBreak() {
        guard let last = units.last, last != 0x2028 else {
            return
        }
        if last == 0x20 {
            units.removeLast()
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
        let linkEdges = clamped.flatMap { span -> [Int] in
            if case .link = span.style {
                return [span.range.lowerBound, span.range.upperBound]
            }
            return []
        }
        let split = clamped.flatMap { span -> [InlineSpan] in
            guard case .code = span.style else {
                return [span]
            }
            return Self.pieces(of: span.range, around: standIns, cutAt: linkEdges).map { InlineSpan($0, span.style) }
        }
        let codes = split.filter { if case .code = $0.style { true } else { false } }.map(\.range)
        let kept = split.filter { span in
            if case .code = span.style {
                return true
            }
            // Bold code is Markdown (`**`code`**`); bold over part of it isn't, nor is a link from inside it out over an
            // image, which saving would stretch over all of it.
            return !codes.contains { $0.overlaps(span.range) && !span.range.contains($0) }
        }
        return InlineContent(text: String(decoding: units, as: UTF16.self), spans: kept.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    /// `range` less the one-unit runs at `offsets` (sorted), as the non-empty runs between them, also parted at `edges`.
    private static func pieces(of range: Range<Int>, around offsets: [Int], cutAt edges: [Int]) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        var start = range.lowerBound
        for offset in offsets where range.contains(offset) && offset >= start {
            if start < offset {
                pieces.append(start..<offset)
            }
            start = offset + 1
        }
        if start < range.upperBound {
            pieces.append(start..<range.upperBound)
        }
        let cuts = Set(edges).sorted()
        return pieces.flatMap { piece in
            var parts: [Range<Int>] = []
            var start = piece.lowerBound
            for cut in cuts where cut > start && cut < piece.upperBound {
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
        func goes(_ span: InlineSpan) -> Bool {
            codes.contains { $0.range.overlaps(span.range) && !span.range.contains($0.range) }
        }
        func covering(_ offset: Int) -> [InlineSpan] {
            spans.filter { !isCode($0) && !goes($0) && $0.range.contains(offset) }
        }
        var joined: [InlineSpan] = []
        for span in codes.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if let last = joined.last, last.range.upperBound == span.range.lowerBound, case .code(let left) = last.style,
               case .code(let right) = span.style, covering(last.range.upperBound - 1) == covering(span.range.lowerBound) {
                joined[joined.count - 1] = InlineSpan(last.range.lowerBound..<span.range.upperBound, .code(backticks: max(left, right)))
            } else {
                joined.append(span)
            }
        }
        return spans.filter { !isCode($0) } + joined
    }
}
