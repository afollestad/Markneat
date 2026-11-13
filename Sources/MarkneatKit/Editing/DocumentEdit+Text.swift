import Foundation

/// Replacing text inside one leaf, as Find's Replace does: the replacement takes the styles of the text it replaces.
extension MarkdownDocument {
    /// Replaces `range` of leaf `index`'s display text (`PlainTextProjection`) with `string`. Returns whether it could: a
    /// range across a table row's cells, or in a leaf with no text, is left alone.
    @discardableResult
    public mutating func replaceText(in range: Range<Int>, ofLeaf index: Int, with string: String) -> Bool {
        let content = content(at: index)
        guard range.lowerBound >= 0, range.upperBound <= content.length else {
            return false
        }
        switch content {
        case .inline(let inline):
            replaceContent(at: index, with: .inline(inline.replacing(range, with: string)))
        case .text(let text):
            var units = Array(text.utf16)
            units.replaceSubrange(range, with: Array(string.utf16))
            replaceContent(at: index, with: .text(String(decoding: units, as: UTF16.self)))
        case .cells(var cells):
            let separator = PlainTextProjection.cellSeparator.utf16.count
            var start = 0
            for (cell, inline) in cells.enumerated() {
                let end = start + inline.length
                if range.lowerBound >= start, range.upperBound <= end {
                    cells[cell] = inline.replacing((range.lowerBound - start)..<(range.upperBound - start), with: string)
                    replaceContent(at: index, with: .cells(cells))
                    return true
                }
                start = end + separator
            }
            return false
        case .none:
            return false
        }
        return true
    }
}

extension InlineContent {
    /// This content with `range` of its text replaced by `string`. A style covering the whole range covers the
    /// replacement too, as text typed over a selection inside it would; one-character runs (images, line breaks) in the
    /// range go with it; origins the range touches are dropped, since their source no longer reads as the text.
    public func replacing(_ range: Range<Int>, with string: String) -> InlineContent {
        let replacement = Array(string.utf16)
        let delta = replacement.count - range.count
        var units = Array(text.utf16)
        units.replaceSubrange(range, with: replacement)
        func shifted(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound + delta)..<(range.upperBound + delta)
        }
        let spans = spans.compactMap { span -> InlineSpan? in
            let (lower, upper) = (span.range.lowerBound, span.range.upperBound)
            if upper <= range.lowerBound {
                return span
            }
            if lower >= range.upperBound {
                return InlineSpan(shifted(span.range), span.style)
            }
            if lower <= range.lowerBound, upper >= range.upperBound {
                return span.style.stretches ? InlineSpan(lower..<(upper + delta), span.style) : nil
            }
            // Inside the range, it goes with the text; partly inside, the part that remains stays, without the
            // replacement.
            guard span.style.stretches, lower < range.lowerBound || upper > range.upperBound else {
                return nil
            }
            if lower < range.lowerBound {
                return InlineSpan(lower..<range.lowerBound, span.style)
            }
            return InlineSpan((range.lowerBound + replacement.count)..<(upper + delta), span.style)
        }
        let origins = origins.compactMap { origin -> InlineOrigin? in
            if origin.displayRange.upperBound <= range.lowerBound {
                return origin
            }
            if origin.displayRange.lowerBound >= range.upperBound {
                return InlineOrigin(displayRange: shifted(origin.displayRange), source: origin.source)
            }
            return nil
        }
        return InlineContent(text: String(decoding: units, as: UTF16.self), spans: spans, origins: origins)
    }
}

private extension InlineStyle {
    /// Styles that stretch over text replacing some of theirs; breaks and images are one character each and go with it.
    var stretches: Bool {
        switch self {
        case .strong, .emphasis, .strikethrough, .code, .underline, .link, .raw:
            true
        case .image, .softBreak, .hardBreak:
            false
        }
    }
}
