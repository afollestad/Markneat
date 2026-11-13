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
    /// cell is one line, so its breaks become spaces. Styles inside code go: Markdown can't write them there.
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
        let codes = spans.filter { if case .code = $0.style { true } else { false } }.map(\.range)
        let kept = spans.compactMap { span -> InlineSpan? in
            let range = span.range.clamped(to: 0..<length)
            guard !range.isEmpty else {
                return nil
            }
            if case .code = span.style {
                return InlineSpan(range, span.style)
            }
            // Bold code is Markdown (`**`code`**`); bold inside part of it isn't.
            if codes.contains(where: { $0.lowerBound <= range.lowerBound && range.upperBound <= $0.upperBound && $0 != range }) {
                return nil
            }
            return InlineSpan(range, span.style)
        }
        return InlineContent(text: String(decoding: units, as: UTF16.self), spans: kept.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }
}
