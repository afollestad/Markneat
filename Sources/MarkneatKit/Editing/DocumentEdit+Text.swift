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
    /// range go with it; origins the range touches are dropped, since their source no longer reads as the text. An
    /// autolink (a bare or bracketed URL or address, whose text is its destination by its syntax) goes to the address
    /// its text shows afterwards when that's still one GFM would link whole (`ownAddress(_:)`); otherwise, and for any
    /// other link, the destination stays.
    public func replacing(_ range: Range<Int>, with string: String) -> InlineContent {
        let replacement = Array(string.utf16)
        let delta = replacement.count - range.count
        let original = Array(text.utf16)
        var units = original
        units.replaceSubrange(range, with: replacement)
        func shifted(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound + delta)..<(range.upperBound + delta)
        }
        func kept(_ span: InlineSpan, as kept: Range<Int>) -> InlineSpan {
            keeping(span, over: kept, of: units, before: original)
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
                return span.style.stretches ? kept(span, as: lower..<(upper + delta)) : nil
            }
            // Inside the range, it goes with the text; partly inside, the part that remains stays, without the
            // replacement.
            guard span.style.stretches, lower < range.lowerBound || upper > range.upperBound else {
                return nil
            }
            if lower < range.lowerBound {
                return kept(span, as: lower..<range.lowerBound)
            }
            return kept(span, as: (range.lowerBound + replacement.count)..<(upper + delta))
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

extension InlineContent {
    /// `span` over `kept` of the edited text `units` (`original` before the edit): an autolink edited into another
    /// address GFM links whole, of the same kind (a URL stays one, rather than a `www.` link that would go to `http://`),
    /// goes there (`ownAddress(_:)`). One sharing its text with another link (cmark-gfm's inside an HTML `<a>`) keeps
    /// its destination with it.
    fileprivate func keeping(_ span: InlineSpan, over kept: Range<Int>, of units: [UInt16], before original: [UInt16]) -> InlineSpan {
        guard case .link(var link) = span.style, link.form == .autolink, span.range.upperBound <= original.count,
              kept.upperBound <= units.count,
              let scheme = link.ownAddressScheme(showing: String(decoding: original[span.range], as: UTF16.self)),
              !spans.contains(where: { other in
                  guard case .link = other.style else {
                      return false
                  }
                  return other != span && other.range.overlaps(span.range)
              }),
              case let shown = String(decoding: units[kept], as: UTF16.self), Self.ownAddress(shown) == scheme + shown else {
            return InlineSpan(kept, span.style)
        }
        link.destination = scheme + shown
        return InlineSpan(kept, .link(link))
    }

    /// The destination GFM gives `text` alone when it reads as one link over all of it showing its own address (a URL,
    /// a `www.` link, an address), or `nil`: text that reads as anything else (words, part of an address, nothing)
    /// can't be an autolink's text and destination at once. The form a save writes it in (`<…>`, or an inline link for a
    /// `www.` one) must read back as that link too, or the save would fall back to safe mode (`me@e_x.com`, which GFM
    /// links bare but CommonMark's `<…>` doesn't take).
    static func ownAddress(_ text: String) -> String? {
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        let written = MarkdownEscaper.escapeInline(Substring(text), before: nil, after: nil, safe: false)
        guard let destination = soleLink(in: written, showing: text), link(destination, holds: text) else {
            return nil
        }
        return destination
    }

    /// The destination of the one link `markdown` reads as, over all of its text `shown` and showing its own address.
    private static func soleLink(in markdown: String, showing shown: String) -> String? {
        let read = InlineParser.parse(Array(markdown.utf8), references: ReferenceTable())
        guard read.text == shown, read.spans.count == 1, let span = read.spans.first, span.range == 0..<read.length,
              case .link(let link) = span.style, link.ownAddressScheme(showing: shown) != nil else {
            return nil
        }
        return link.destination
    }

    private static func link(_ destination: String, holds shown: String) -> Bool {
        soleLink(in: InlineSerializer.linkHoldingAnywhere(shown, destination: destination), showing: shown) == destination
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

/// Replacing text that can run across leaves, as text typed over a selection would: what Writing Tools and assistive
/// apps (VoiceOver's text insertion, dictation) hand the editor as plain strings with line breaks in them.
extension MarkdownDocument {
    /// Replaces the text from `start` to `end` with `string`, keeping the display offsets exactly as `string` lays them
    /// out (a break for each line feed), so a caller tracking offsets across the leaves (`DocumentText`) can go on
    /// replacing. A U+2028 becomes a hard break.
    ///
    /// Where `string` has a line for each leaf the range touches (a rewrite that keeps its paragraphs), each line
    /// replaces its own leaf's part, and the leaves keep their kinds and containers: a heading stays a heading, a list
    /// item an item. Otherwise it goes in as typed over the selection: the ends join, the first's kind winning
    /// (`delete(from:to:)`), and each line feed splits the block as Return does. Within one leaf, a style covering the
    /// whole range covers the replacement too (`InlineContent.replacing`), so a corrected word stays bold. Returns where
    /// the inserted text ends, or `nil`, leaving the document as it was, where a leaf on the way holds no inline text
    /// (code, a table row, a divider).
    @discardableResult
    public mutating func replaceText(from start: DocumentPosition, to end: DocumentPosition, with string: String) -> DocumentPosition? {
        let (start, end) = (min(start, end), max(start, end))
        guard start.index >= 0, end.index < leaves.count, (start.index...end.index).allSatisfy(takesTypedText) else {
            return nil
        }
        var edited = self
        let lines = string.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.count == end.index - start.index + 1 {
            for (number, line) in lines.enumerated() {
                let index = start.index + number
                let lower = number == 0 ? start.offset : 0
                let upper = index == end.index ? end.offset : edited.content(at: index).length
                guard lower <= upper, edited.replaceLine(lower..<upper, ofLeaf: index, with: line) else {
                    return nil
                }
            }
            self = edited
            return DocumentPosition(index: end.index, offset: (lines.count == 1 ? start.offset : 0) + (lines.last ?? "").utf16.count)
        }
        // An empty item or quote at the start is text to join onto, as typing into it would make it; left empty, the
        // deletion would take it whole, with the break the offsets count.
        if edited.leaves[start.index].kind == .empty {
            edited.changeKind(at: start.index, to: .paragraph)
        }
        var caret = edited.delete(from: start, to: end)
        for (number, line) in lines.enumerated() {
            if number > 0 {
                // The next part goes right after this one, or the text no longer reads as `string` lays it out (at a list
                // item's end, Return puts the new item after the item's nested blocks).
                guard let next = edited.split(at: caret), next == caret.index + 1 else {
                    return nil
                }
                caret = DocumentPosition(index: next, offset: 0)
            }
            guard caret.index < edited.leaves.count, edited.takesTypedText(caret.index),
                  edited.replaceLine(caret.offset..<caret.offset, ofLeaf: caret.index, with: line) else {
                return nil
            }
            caret.offset += line.utf16.count
        }
        self = edited
        return caret
    }

    /// Whether leaf `index` holds inline text that typing goes into, or is an empty block (an empty item or quote) that
    /// typing makes a paragraph in its container.
    func takesTypedText(_ index: Int) -> Bool {
        switch leaves[index].kind {
        case .paragraph, .heading, .empty:
            true
        default:
            false
        }
    }

    /// Replaces `range` of leaf `index`'s inline text with `line`, which holds no line feed; a U+2028 in it becomes a
    /// hard break.
    private mutating func replaceLine(_ range: Range<Int>, ofLeaf index: Int, with line: String) -> Bool {
        guard !line.isEmpty || !range.isEmpty else {
            return true
        }
        if leaves[index].kind == .empty {
            changeKind(at: index, to: .paragraph)
        }
        guard case .inline(let inline) = content(at: index), range.lowerBound >= 0, range.upperBound <= inline.length else {
            return false
        }
        var replaced = inline.replacing(range, with: line)
        var offset = range.lowerBound
        for unit in line.utf16 {
            if unit == 0x2028 {
                replaced.spans.append(InlineSpan(offset..<(offset + 1), .hardBreak(.backslash)))
            }
            offset += 1
        }
        // Stable, so spans starting together keep the order they had.
        replaced.spans = replaced.spans.enumerated()
            .sorted { ($0.element.range.lowerBound, $0.offset) < ($1.element.range.lowerBound, $1.offset) }
            .map(\.element)
        replaceContent(at: index, with: .inline(replaced))
        settleLists(around: index)
        return true
    }
}
