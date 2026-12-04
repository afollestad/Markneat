import Foundation

/// The inline styles Format ▸, the toolbar, and their shortcuts toggle, each written new the way Markneat writes it.
public enum InlineFormat: Int, Sendable, Hashable, CaseIterable {
    case bold
    case italic
    case underline
    case strikethrough
    case code

    /// The style a new span of this format gets.
    public var style: InlineStyle {
        switch self {
        case .bold:
            .strong(.asterisk)
        case .italic:
            .emphasis(.asterisk)
        case .underline:
            .underline(tag: "u")
        case .strikethrough:
            .strikethrough(.tilde(count: 2))
        case .code:
            .code(backticks: 1)
        }
    }

    /// Whether `style` is this format, however it's written (`__bold__`, `<b>`).
    public func matches(_ style: InlineStyle) -> Bool {
        switch (self, style) {
        case (.bold, .strong), (.italic, .emphasis), (.underline, .underline), (.strikethrough, .strikethrough), (.code, .code):
            true
        default:
            false
        }
    }
}

extension InlineContent {
    /// Whether every character of `range` but its line breaks, and the spaces at its ends (which `setting` leaves out),
    /// is `format`.
    public func has(_ format: InlineFormat, in range: Range<Int>) -> Bool {
        let range = trimmingSpaces(range.clamped(to: 0..<length))
        let covering = spans.filter { format.matches($0.style) }.map(\.range)
        let breaks = Set(spans.filter(\.style.isBreak).flatMap { Array($0.range) })
        var sawText = false
        for offset in range where !breaks.contains(offset) {
            sawText = true
            guard covering.contains(where: { $0.contains(offset) }) else {
                return false
            }
        }
        return sawText
    }

    /// This content with `format` over `range` (`isOn`), or taken off it. Added, it joins the spans of the format it
    /// touches, and leaves out spaces at the range's ends, which a delimiter can't sit beside; taken off, spans of it
    /// around the range keep their parts outside it. Spans it makes or cuts are written new (`InlineFormat.style`), as
    /// are the runs under them (their origins go): `__bo__ld` wouldn't read as bold, where `**bo**ld` does.
    public func setting(_ format: InlineFormat, _ isOn: Bool, in range: Range<Int>) -> InlineContent {
        var range = range.clamped(to: 0..<length)
        if isOn {
            guard let fitted = fittedRange(for: format, trimmingSpaces(range)) else {
                return self
            }
            range = fitted
        } else {
            // Taken off part of code, an image, a footnote marker or raw text, it comes off the whole run, which Markdown
            // writes as one.
            range = widened(range) { $0.isAtomic }
        }
        guard !range.isEmpty else {
            return self
        }
        var kept: [InlineSpan] = []
        var touched = range
        var added: [InlineSpan] = []
        for span in spans where !(format == .code && isOn && !format.matches(span.style) && range.contains(span.range)) {
            // (Code shows its text literally: the styles inside it go, which `fittedRange` let through.)
            guard format.matches(span.style), span.range.overlaps(range) || isOn && span.range.touches(range) else {
                kept.append(span)
                continue
            }
            touched = min(touched.lowerBound, span.range.lowerBound)..<max(touched.upperBound, span.range.upperBound)
            if !isOn {
                added += span.range.pieces(outside: range).map { InlineSpan($0, format.style) }
            }
        }
        if isOn {
            // Joined with the code beside it, the run must still take nothing it can't.
            if format == .code, touched != range, fittedRange(for: format, touched) == nil {
                return self
            }
            added.append(InlineSpan(touched, format.style))
        }
        var result = self
        result.spans = (kept + added).sorted { $0.range.lowerBound < $1.range.lowerBound }
        result.origins = origins.filter { !$0.displayRange.overlaps(touched) }
        return result
    }

    /// The link at `offset`: the one whose text holds it, or ends at it (a caret just after a link's last character is
    /// still in it for ⌘K).
    public func link(at offset: Int) -> (range: Range<Int>, link: LinkSpec)? {
        for span in spans {
            guard case .link(let link) = span.style else {
                continue
            }
            if span.range.contains(offset) || (span.range.upperBound == offset && offset > span.range.lowerBound) {
                return (span.range, link)
            }
        }
        return nil
    }

    /// This content with `link` over `range` (written inline), any link overlapping it taken off first; `nil` only takes
    /// links off. Code, images, footnote markers and raw text it meets it takes whole, as Markdown would write it.
    public func settingLink(_ link: LinkSpec?, in range: Range<Int>) -> InlineContent {
        let range = widened(range.clamped(to: 0..<length)) { $0.isAtomic }
        var result = self
        var touched = range
        result.spans = spans.filter { span in
            guard case .link = span.style, span.range.overlaps(range) else {
                return true
            }
            touched = min(touched.lowerBound, span.range.lowerBound)..<max(touched.upperBound, span.range.upperBound)
            return false
        }
        if let link, !range.isEmpty {
            result.spans.append(InlineSpan(range, .link(link)))
            result.spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        }
        result.origins = origins.filter { !$0.displayRange.overlaps(touched) }
        return result
    }

    /// Whether taking the links off `range` (`settingLink(nil, in:)`) sticks: written and read back, no link covers a
    /// removed link's whole text again. GFM links a bare URL, a `www.` link, or an address by itself, and no escape keeps
    /// one plain for long (cmark-gfm links an address through an escaped `@`, and an escape goes once its text run is
    /// rewritten), so Remove Link isn't offered there. A link whose text only holds an address among other words can go:
    /// the address alone links itself afterwards, as Markdown reads it.
    public func canRemoveLink(in range: Range<Int>, references: ReferenceTable = ReferenceTable()) -> Bool {
        let range = widened(range.clamped(to: 0..<length)) { $0.isAtomic }
        let links = spans.filter { span in
            if case .link = span.style {
                return true
            }
            return false
        }
        // An autolink inside another link (cmark-gfm's in an HTML `<a>`) is Markdown's own reading, and comes back anyway.
        let removed = links.filter { span in
            guard span.range.overlaps(range) else {
                return false
            }
            guard case .link(let link) = span.style, link.form == .autolink else {
                return true
            }
            return !links.contains { other in
                guard case .link(let outer) = other.style, outer.form != .autolink else {
                    return false
                }
                return other.range.lowerBound <= span.range.lowerBound && span.range.upperBound <= other.range.upperBound
            }
        }.map(\.range)
        guard !removed.isEmpty else {
            return true
        }
        let unlinked = settingLink(nil, in: range)
        let plain = InlineSerializer(content: unlinked, context: .paragraph, safe: false).markdown()
        let reread = InlineParser.parse(Array(plain.utf8), references: references)
        // Text that reads back otherwise can't be compared by offset; the save check judges that.
        guard reread.text == unlinked.text else {
            return true
        }
        return !reread.spans.contains { span in
            guard case .link = span.style else {
                return false
            }
            return removed.contains { span.range.lowerBound <= $0.lowerBound && $0.upperBound <= span.range.upperBound }
        }
    }

    /// Whether toggling `format` over `range` does anything: it takes it off, or can put it on there (`fittedRange`).
    public func canToggle(_ format: InlineFormat, in range: Range<Int>) -> Bool {
        let trimmed = trimmingSpaces(range.clamped(to: 0..<length))
        return !trimmed.isEmpty && (has(format, in: trimmed) || fittedRange(for: format, trimmed) != nil)
    }

    /// The range `format` goes over when asked to cover `range`, as Markdown can write it, or `nil` when it can't go there.
    /// Code takes no image, footnote marker, break, raw text, or link (a link around it all is fine), and no style crossing
    /// its edges; it takes in the styles inside it. Any other style takes whole every code span, image, footnote marker,
    /// raw run, and link it meets.
    func fittedRange(for format: InlineFormat, _ range: Range<Int>) -> Range<Int>? {
        guard format == .code else {
            return widened(range) { $0.isAtomic || $0.isLink }
        }
        for span in spans where span.range.overlaps(range) && !format.matches(span.style) {
            let inside = range.lowerBound <= span.range.lowerBound && span.range.upperBound <= range.upperBound
            let around = span.range.lowerBound <= range.lowerBound && range.upperBound <= span.range.upperBound
            switch span.style {
            case .image, .footnoteReference, .softBreak, .hardBreak, .raw:
                return nil
            case .link where !around:
                return nil
            default:
                if !inside, !around {
                    return nil
                }
            }
        }
        return range
    }

    /// `range` grown until no span that `isWhole` holds runs across its edges.
    private func widened(_ range: Range<Int>, isWhole: (InlineStyle) -> Bool) -> Range<Int> {
        var result = range
        var grew = true
        while grew {
            grew = false
            for span in spans where isWhole(span.style) && span.range.overlaps(result) {
                let union = min(result.lowerBound, span.range.lowerBound)..<max(result.upperBound, span.range.upperBound)
                if union != result {
                    result = union
                    grew = true
                }
            }
        }
        return result
    }

    /// `range` without the spaces at its ends.
    private func trimmingSpaces(_ range: Range<Int>) -> Range<Int> {
        let units = Array(text.utf16)
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, Self.isSpace(units[lower]) {
            lower += 1
        }
        while upper > lower, Self.isSpace(units[upper - 1]) {
            upper -= 1
        }
        return lower..<upper
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x2028 || unit == 0xA0
    }
}

extension InlineStyle {
    /// Code, an image, a footnote marker, or raw text: a run Markdown writes as one piece, which no other style can start
    /// or end inside.
    var isAtomic: Bool {
        switch self {
        case .code, .image, .footnoteReference, .raw:
            true
        default:
            false
        }
    }

    /// A soft or hard line break, which formatting passes over.
    var isBreak: Bool {
        switch self {
        case .softBreak, .hardBreak:
            true
        default:
            false
        }
    }
}

/// Part of a leaf's inline text: a paragraph's or heading's, or (`cell`) one cell's of a table row, its `content` as
/// read, and a range of it.
public struct InlinePart: Sendable, Hashable {
    public let index: Int
    public let cell: Int?
    public let content: InlineContent
    public let range: Range<Int>
}

extension MarkdownDocument {
    /// The parts of the leaves from `start` to `end` that hold inline text: paragraphs, headings, and table cells. Each
    /// leaf is read once.
    public func inlineRanges(from start: DocumentPosition, to end: DocumentPosition) -> [InlinePart] {
        var result: [InlinePart] = []
        forEachInlinePart(from: start, to: end) { part in
            result.append(part)
            return true
        }
        return result
    }

    /// Whether toggling `format` from `start` to `end` can change any text: some part of it can take it, or has it to
    /// take off (`InlineContent.canToggle`). Read up to the first such part only, so a command over a whole large
    /// file asks before committing without reading every leaf twice. The toggle itself may still change nothing (code
    /// over text it can't go on, beside text that has it).
    public func canToggle(_ format: InlineFormat, from start: DocumentPosition, to end: DocumentPosition) -> Bool {
        var found = false
        forEachInlinePart(from: start, to: end) { part in
            found = part.content.canToggle(format, in: part.range)
            return !found
        }
        return found
    }

    /// Hands `body` the parts `inlineRanges` holds, in order, until it returns false.
    private func forEachInlinePart(from start: DocumentPosition, to end: DocumentPosition, _ body: (InlinePart) -> Bool) {
        let (start, end) = (min(start, end), max(start, end))
        guard start.index >= 0, start.index < leaves.count else {
            return
        }
        for index in start.index...min(end.index, leaves.count - 1) {
            let content = content(at: index)
            let lower = index == start.index ? min(max(start.offset, 0), content.length) : 0
            let upper = index == end.index ? min(max(end.offset, lower), content.length) : content.length
            switch content {
            case .inline(let inline):
                if upper > lower, !body(InlinePart(index: index, cell: nil, content: inline, range: lower..<upper)) {
                    return
                }
            case .cells(let cells):
                var cellStart = 0
                for (column, cell) in cells.enumerated() {
                    let covered = (lower..<upper).clamped(to: cellStart..<(cellStart + cell.length))
                    if !covered.isEmpty {
                        let range = (covered.lowerBound - cellStart)..<(covered.upperBound - cellStart)
                        if !body(InlinePart(index: index, cell: column, content: cell, range: range)) {
                            return
                        }
                    }
                    cellStart += cell.length + 1
                }
            case .text, .none:
                continue
            }
        }
    }

    /// Whether all the inline text from `start` to `end` is `format`: what toggling it there would take off.
    public func has(_ format: InlineFormat, from start: DocumentPosition, to end: DocumentPosition) -> Bool {
        Self.allHave(format, inlineRanges(from: start, to: end))
    }

    private static func allHave(_ format: InlineFormat, _ parts: [InlinePart]) -> Bool {
        !parts.isEmpty && parts.allSatisfy { part in
            part.content.has(format, in: part.range) || Array(part.content.text.utf16)[part.range].allSatisfy { $0 == 0x2028 || $0 == 0x20 }
        }
    }

    /// Format ▸ Bold and the like over the text from `start` to `end`: taken off where all of it has it, put on
    /// otherwise. Only paragraphs, headings, and table cells take it; code and other text blocks are left as they are.
    /// Returns the leaves it changed.
    @discardableResult
    public mutating func toggle(_ format: InlineFormat, from start: DocumentPosition, to end: DocumentPosition) -> [Int] {
        let parts = inlineRanges(from: start, to: end)
        let turnsOn = !Self.allHave(format, parts)
        var changed: [Int] = []
        var rowCells: [InlineContent]?
        var row: Int?
        func finishRow() {
            if let row, let rowCells, case .cells(let cells) = content(at: row), cells != rowCells {
                replaceContent(at: row, with: .cells(rowCells))
                changed.append(row)
            }
            rowCells = nil
        }
        for part in parts {
            guard let cell = part.cell else {
                finishRow()
                row = nil
                let styled = part.content.setting(format, turnsOn, in: part.range)
                if styled != part.content {
                    replaceContent(at: part.index, with: .inline(styled))
                    changed.append(part.index)
                }
                continue
            }
            if row != part.index {
                finishRow()
                row = part.index
                if case .cells(let cells) = content(at: part.index) {
                    rowCells = cells
                }
            }
            if rowCells?.indices.contains(cell) == true {
                rowCells?[cell] = part.content.setting(format, turnsOn, in: part.range)
            }
        }
        finishRow()
        return changed
    }

    /// Links `range` of leaf `index`'s text (a paragraph's or heading's, or one table cell's, `inlineText(at:covering:)`)
    /// to `destination`, or, `nil`, takes the links there off.
    public mutating func setLink(_ destination: String?, in range: Range<Int>, at index: Int) {
        guard let text = inlineText(at: index, covering: range) else {
            return
        }
        let content = text.content
        let range = text.local(range)
        // The title of a link the range is in, not of one that only ends where it starts.
        let title = content.link(at: range.lowerBound).flatMap { $0.range.contains(range.lowerBound) ? $0.link.title : nil }
        let link = destination.map { LinkSpec(destination: $0, title: title) }
        replaceInlineText(text, at: index, with: content.settingLink(link, in: range))
    }

    /// `text` linked to `destination`, in place of leaf `index`'s text in `range` (empty, to put it at a caret; in a table
    /// row, within one cell). Returns the linked text's range.
    ///
    /// The text goes in as one line, its line breaks spaces: a link's text can't end a block's line. It takes on the
    /// bold, italic, strikethrough, or underline the whole range lies in (a caret inside bold, or a link's own text), as
    /// typing there would; at a caret on such a run's edge, it's left out of it. The link the range is, whole, keeps its
    /// title.
    @discardableResult
    public mutating func insertLink(text: String, destination: String, replacing range: Range<Int>, in index: Int) -> Range<Int> {
        guard let inline = inlineText(at: index, covering: range) else {
            return range
        }
        let content = inline.content
        let range = inline.local(range).clamped(to: 0..<content.length)
        let line = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: " ")
        let count = line.utf16.count
        let title = content.spans.lazy.compactMap { span -> String? in
            guard span.range == range, case .link(let link) = span.style else {
                return nil
            }
            return link.title
        }.first
        var spans = [InlineSpan(0..<count, .link(LinkSpec(destination: destination, title: title)))]
        for span in content.spans where span.style.isEmphasisLike && span.range.lowerBound <= range.lowerBound
            && range.upperBound <= span.range.upperBound
            && (!range.isEmpty || (span.range.lowerBound < range.lowerBound && range.upperBound < span.range.upperBound)) {
            spans.append(InlineSpan(0..<count, span.style))
        }
        let linked = InlineContent(text: line, spans: spans)
        let joined = content.slice(0..<range.lowerBound).appending(linked).appending(content.slice(range.upperBound..<content.length))
        replaceInlineText(inline, at: index, with: joined)
        return inline.leaf(range.lowerBound..<(range.lowerBound + count))
    }
}

extension Range where Bound == Int {
    /// Whether this range ends where `other` starts, or starts where it ends.
    fileprivate func touches(_ other: Range<Int>) -> Bool {
        upperBound == other.lowerBound || lowerBound == other.upperBound
    }

    /// Whether `other` lies within this range.
    fileprivate func contains(_ other: Range<Int>) -> Bool {
        lowerBound <= other.lowerBound && other.upperBound <= upperBound
    }

    /// The parts of this range before and after `other`.
    fileprivate func pieces(outside other: Range<Int>) -> [Range<Int>] {
        var pieces: [Range<Int>] = []
        if lowerBound < other.lowerBound {
            pieces.append(lowerBound..<other.lowerBound)
        }
        if upperBound > other.upperBound {
            pieces.append(other.upperBound..<upperBound)
        }
        return pieces
    }
}
