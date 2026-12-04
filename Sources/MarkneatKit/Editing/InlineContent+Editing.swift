import Foundation

extension InlineContent {
    /// Plain text with no styling, its line breaks made hard breaks.
    public init(plain text: String) {
        var display = ""
        var spans: [InlineSpan] = []
        // Counted as lines go in: the text so far counted afresh for each would take a long code block's square.
        var offset = 0
        for line in text.components(separatedBy: "\n").enumerated() {
            if line.offset > 0 {
                display += "\u{2028}"
                spans.append(InlineSpan(offset..<(offset + 1), .hardBreak(.backslash)))
                offset += 1
            }
            display += line.element
            offset += line.element.utf16.count
        }
        self.init(text: display, spans: spans)
    }

    /// The content within `range` of `text` (UTF-16 offsets): spans clipped to it, and origins kept when wholly inside.
    /// A styled run's source can't be cut; a plain-text run that `range` cuts keeps the source of its part
    /// (`InlineOrigin.keptEnds`), so a block split by Return keeps both halves' bytes.
    public func slice(_ range: Range<Int>) -> InlineContent {
        let range = range.clamped(to: 0..<length)
        let units = Array(text.utf16)
        let spans = spans.compactMap { span -> InlineSpan? in
            let clipped = span.range.clamped(to: range)
            return clipped.isEmpty ? nil : InlineSpan(shift(clipped, by: -range.lowerBound), span.style)
        }
        let origins = origins.flatMap { origin -> [InlineOrigin] in
            if range.contains(origin.displayRange), !origin.displayRange.isEmpty {
                return [InlineOrigin(displayRange: shift(origin.displayRange, by: -range.lowerBound), source: origin.source)]
            }
            let part = origin.displayRange.clamped(to: range)
            guard !part.isEmpty, !self.spans.contains(where: { $0.range.overlaps(origin.displayRange) }) else {
                return []
            }
            // The run's start or its end, whichever the part holds; a middle part holds neither.
            let ends: InlineOrigin.Ends
            if part.lowerBound == origin.displayRange.lowerBound {
                ends = .start
            } else if part.upperBound == origin.displayRange.upperBound {
                ends = .end
            } else {
                return []
            }
            let shown = String(decoding: units[origin.displayRange], as: UTF16.self)
            let kept = String(decoding: units[part], as: UTF16.self)
            return InlineOrigin.keptEnds(source: origin.source, shown: shown, edited: kept, ends: ends).map { end in
                InlineOrigin(displayRange: shift(end.displayRange, by: part.lowerBound - range.lowerBound), source: end.source)
            }
        }
        return InlineContent(text: String(decoding: units[range], as: UTF16.self), spans: spans, origins: origins)
    }

    /// This content followed by `other`. A style running up to the join and continuing past it becomes one span, and
    /// origins under a joined span are dropped: their source closes a delimiter the joined span no longer closes.
    ///
    /// Code spans meeting there join whatever their fences (written side by side, their backticks would run together),
    /// but only where the same other styles cover both sides: joined across a link's edge, the link would have to take
    /// in the rest of the code. The editor joins code the same way (`InlineExtractor`).
    public func appending(_ other: InlineContent) -> InlineContent {
        let offset = length
        var spans = spans
        var joined: [Range<Int>] = []
        for span in other.spans {
            let moved = InlineSpan(shift(span.range, by: offset), span.style)
            if moved.range.lowerBound == offset,
               let index = spans.firstIndex(where: { $0.range.upperBound == offset && joins($0.style, span.style, with: other) }) {
                var style = span.style
                if case .code(let left) = spans[index].style, case .code(let right) = span.style {
                    style = .code(backticks: max(left, right))
                }
                spans[index] = InlineSpan(spans[index].range.lowerBound..<moved.range.upperBound, style)
                joined.append(spans[index].range)
            } else {
                spans.append(moved)
            }
        }
        spans.sort { $0.range.lowerBound < $1.range.lowerBound }
        let origins = (origins + other.origins.map { InlineOrigin(displayRange: shift($0.displayRange, by: offset), source: $0.source) })
            .filter { origin in !joined.contains { $0.overlaps(origin.displayRange) } }
        return InlineContent(text: text + other.text, spans: spans, origins: origins)
    }

    /// Whether `left`, ending this content, and `right`, starting `other`, read as one run.
    private func joins(_ left: InlineStyle, _ right: InlineStyle, with other: InlineContent) -> Bool {
        guard case .code = left, case .code = right else {
            return right.joins && left == right
        }
        func covering(_ offset: Int, in spans: [InlineSpan]) -> Set<InlineStyle> {
            Set(spans.filter { span in
                guard case .code = span.style else {
                    return span.range.contains(offset)
                }
                return false
            }.map(\.style))
        }
        return covering(length - 1, in: spans) == covering(0, in: other.spans)
    }

    private func shift(_ range: Range<Int>, by offset: Int) -> Range<Int> {
        (range.lowerBound + offset)..<(range.upperBound + offset)
    }
}

private extension InlineStyle {
    /// Styles that read as one run when two pieces meet; breaks, images, footnote markers and raw source stay separate.
    var joins: Bool {
        switch self {
        case .strong, .emphasis, .strikethrough, .code, .underline, .link:
            true
        case .image, .footnoteReference, .softBreak, .hardBreak, .raw:
            false
        }
    }
}

extension LeafContent {
    /// The length of the text the content displays (`PlainTextProjection`).
    public var length: Int { PlainTextProjection.text(of: self).utf16.count }

    /// The content within `range`. A table row is one unit and comes back whole.
    public func slice(_ range: Range<Int>) -> LeafContent {
        switch self {
        case .inline(let inline):
            return .inline(inline.slice(range))
        case .text(let text):
            let units = Array(text.utf16)
            return .text(String(decoding: units[range.clamped(to: 0..<units.count)], as: UTF16.self))
        case .cells, .none:
            return self
        }
    }

    /// The content as inline text: a text block's lines become hard-broken lines, a row's cells one line.
    public var asInline: InlineContent {
        switch self {
        case .inline(let inline):
            inline
        case .text(let text):
            InlineContent(plain: text)
        case .cells(let cells):
            cells.dropFirst().reduce(cells.first ?? .empty) { $0.appending(InlineContent(text: " ")).appending($1) }
        case .none:
            .empty
        }
    }

    /// The content as plain text, as a code block holds it: hard breaks become line breaks.
    public var asText: String {
        PlainTextProjection.text(of: self).replacingOccurrences(of: "\u{2028}", with: "\n")
    }

    /// The content as a code block or other text block takes it in: styled inline text as its Markdown, a line per line
    /// break, so its images, footnote markers and links' addresses stay in the text; plain text as it reads.
    public var asSourceText: String {
        guard case .inline(let inline) = self, inline.spans.contains(where: { !$0.style.isBreak }) else {
            return asText
        }
        let units = Array(inline.text.utf16)
        var lines: [String] = []
        var start = 0
        for span in inline.spans where span.style.isBreak && span.range.lowerBound >= start {
            lines.append(Self.markdown(of: inline.slice(start..<span.range.lowerBound)))
            start = span.range.upperBound
        }
        lines.append(Self.markdown(of: inline.slice(start..<units.count)))
        return lines.joined(separator: "\n")
    }

    private static func markdown(of line: InlineContent) -> String {
        InlineSerializer(content: line, context: .paragraph, safe: false).markdown()
    }
}
