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

    /// `style` over the text from `start`, when there is any.
    mutating func addSpan(_ style: InlineStyle, from start: Int) {
        guard start < units.count else {
            return
        }
        spans.append(InlineSpan(start..<units.count, style))
    }

    /// The text read so far, trimmed, as content (`nil` when there's none), and an empty buffer for what comes next. A
    /// cell is one line, so its breaks become spaces. Code ends before an image or line break in it and starts again
    /// after, as a browser shows them; left inside, its stand-in character would be saved as code text. Other styles
    /// inside code go: Markdown can't write them there.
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
        let clamped = spans.compactMap { span -> InlineSpan? in
            let range = span.range.clamped(to: 0..<length)
            return range.isEmpty ? nil : InlineSpan(range, span.style)
        }
        let standIns = clamped.compactMap { span -> Int? in
            switch span.style {
            case .image, .hardBreak:
                span.range.lowerBound
            default:
                nil
            }
        }.sorted()
        let split = clamped.flatMap { span -> [InlineSpan] in
            guard case .code = span.style else {
                return [span]
            }
            return Self.pieces(of: span.range, around: standIns).map { InlineSpan($0, span.style) }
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

    /// `range` less the one-unit runs at `offsets` (sorted), as the non-empty runs between them.
    private static func pieces(of range: Range<Int>, around offsets: [Int]) -> [Range<Int>] {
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
        return pieces
    }
}
