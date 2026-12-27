extension InlineSerializer {
    // MARK: Rendering

    /// Walks the text between every boundary, closing and reopening wrappers so their delimiters nest properly.
    func render(text: [UInt16], atoms: [Atom], wrappers spans: [InlineSpan]) -> Output {
        let wrappers = WrapperIndex(spans)
        let points = Self.boundaries(of: atoms.map(\.range) + spans.map(\.range), in: text.count)
        // A paragraph opening with `[` could be a link definition, whose label can run over lines, if a `]:` closed it.
        let opensWithBracket = text.first { $0 != 0x20 && $0 != 0x09 } == UInt16(UInt8(ascii: "["))
        var output = Output()
        var open: [InlineSpan] = []
        var atomIndex = 0
        var walk = WrapperWalk(index: wrappers)
        let markerEnds = footnoteMarkerEnds
        // Where the last marker written ends in the output, and what follows it there would change.
        var marker: (end: Int, edge: FootnoteMarkerEdge)?
        for (start, end) in zip(points, points.dropFirst()) {
            let active = walk.active(from: start, to: end)
            // Close from the innermost out to the first wrapper that isn't active anymore, then reopen what still is.
            if let firstEnded = open.firstIndex(where: { span in !active.contains { $0 == span } }) {
                for span in open[firstEnded...].reversed() {
                    output.write(closing(span, text: text))
                }
                open.removeSubrange(firstEnded...)
            }
            // Longer spans open first, so they enclose the shorter ones they overlap; of equal ones, links go inside,
            // since an autolink's brackets can hold nothing but its URL.
            let starting = active.filter { span in !open.contains { $0 == span } }
                .sorted { ($0.range.upperBound, $0.style.isLink ? 0 : 1) > ($1.range.upperBound, $1.style.isLink ? 0 : 1) }
            for span in starting {
                output.write(opening(span, text: text))
                open.append(span)
            }
            while atomIndex < atoms.count, atoms[atomIndex].range.upperBound <= start || isText(atoms[atomIndex], at: start, after: output) {
                atomIndex += 1
            }
            if atomIndex < atoms.count, atoms[atomIndex].range.lowerBound == start {
                if let edge = write(atoms[atomIndex], into: &output, endingMarkerAt: markerEnds) {
                    marker = (output.text.utf8.count, edge)
                }
            } else if atomIndex >= atoms.count || atoms[atomIndex].range.lowerBound >= end {
                let before = start > 0 ? Self.character(text, start - 1) : nil
                let after = end < text.count ? writtenStart(at: end, atoms: atoms[atomIndex...], wrappers: wrappers, text: text) : nil
                let escaped = MarkdownEscaper.escapeInline(
                    Substring(Self.string(text, start..<end)),
                    before: before,
                    after: after,
                    safe: safe,
                    definable: opensWithBracket,
                    inLinkText: open.contains { opensBrackets($0, text: text) },
                    footnotes: footnoteEscapes(
                        after: marker.flatMap { $0.end == output.text.utf8.count ? $0.edge : nil }, precedingMarker: startsMarker(at: end))
                )
                output.write(fitted(escaped, before: end, atoms: atoms[atomIndex...], wrappers: wrappers, text: text))
            }
        }
        for span in open.reversed() {
            output.write(closing(span, text: text))
        }
        return output
    }

    /// Whether GFM would link `atom` after `output` where it's a bare link.
    private func isLinked(_ atom: Atom, after output: Output) -> Bool {
        atom.bareLink.map { kind in
            kind.starts(after: output.text.last) && (kind.linksInBrackets || !output.brackets.blockBareLinks)
                && (kind == .address || !Self.endsInAddressStart(output.text))
        } ?? true
    }

    /// Whether `atom` starts at `start` but is to be written as plain text there (`Atom.unlinkedFallback`).
    private func isText(_ atom: Atom, at start: Int, after output: Output) -> Bool {
        atom.range.lowerBound == start && atom.unlinkedFallback == nil && !isLinked(atom, after: output)
    }

    /// Writes `atom`, as GFM would link it where it's a bare link, and where it ends with a footnote's marker (it ends at
    /// one of `markerEnds`, as its `]`), what text right after it would change.
    private func write(_ atom: Atom, into output: inout Output, endingMarkerAt markerEnds: Set<Int>) -> FootnoteMarkerEdge? {
        let endsMarker = atom.markdown.hasSuffix("]") && markerEnds.contains(atom.range.upperBound)
        let startsLine = endsMarker && atom.markdown.hasPrefix("[^") && output.lineIsBlank
        let markdown = isLinked(atom, after: output) ? atom.markdown : atom.unlinkedFallback ?? atom.markdown
        output.write(markdown, isAtom: true, holdsBrackets: atom.holdsBrackets)
        return endsMarker ? FootnoteMarkerEdge(startsLine: startsLine) : nil
    }

    /// An HTML `<code>` run at `range`, whose text is Markdown's, which a bracket would end in a link's text
    /// (`inLinkText`): its markers written as `[^label]` and its images as images, and its text escaped as anywhere
    /// else, around and after them too (`FootnoteEscapes`). Other styles in it are written as its text.
    func htmlCode(_ range: Range<Int>, text: [UInt16], inLinkText: Bool) -> String {
        var written = "<code>"
        var start = range.lowerBound
        var marker: FootnoteMarkerEdge?
        // From the index, in order: a filter of every span, for each of thousands of runs, took seconds to save.
        let held: [(range: Range<Int>, style: InlineStyle?)] = spans.nonEmpty(startingIn: range).filter { span in
            switch span.style {
            case .footnoteReference, .image:
                span.range.upperBound <= range.upperBound
            default:
                false
            }
        }.map { ($0.range, $0.style) }
        for (end, style) in held + [(range.upperBound..<range.upperBound, nil)] where end.lowerBound >= start {
            let isMarker = if case .footnoteReference? = style { true } else { false }
            let piece: String? = switch style {
            case .footnoteReference(let label): Self.footnoteReference(label)
            case .image(let image): Self.image(image, safe: safe)
            default: nil
            }
            written += MarkdownEscaper.escapeInline(
                Substring(Self.string(text, start..<end.lowerBound)),
                before: nil,
                after: piece?.first,
                safe: safe,
                inLinkText: inLinkText,
                footnotes: footnoteEscapes(after: marker, precedingMarker: isMarker)
            )
            written += piece ?? ""
            marker = isMarker ? FootnoteMarkerEdge(startsLine: false) : nil
            start = end.upperBound
        }
        return written + "</code>"
    }

    /// Where the content's footnote markers end.
    private var footnoteMarkerEnds: Set<Int> {
        Set(content.spans.compactMap { if case .footnoteReference = $0.style { $0.range.upperBound } else { nil } })
    }

    /// What footnotes change in escaping text right after `marker`, if it is (`FootnoteEscapes`). Without the document's
    /// references (`references`), `[^label]` text is left as it is.
    private func footnoteEscapes(after marker: FootnoteMarkerEdge?, precedingMarker: Bool) -> FootnoteEscapes {
        guard let references else {
            return FootnoteEscapes(marker: marker, precedesMarker: precedingMarker)
        }
        return FootnoteEscapes(
            defines: { InlineContent.showsMarker(String($0), in: references) },
            mayRead: !references.footnotes.isEmpty,
            marker: marker,
            precedesMarker: precedingMarker
        )
    }

    /// The offsets where `ranges` start or end, and the text's ends, in order, none past the text.
    private static func boundaries(of ranges: [Range<Int>], in length: Int) -> [Int] {
        var boundaries = Set([0, length])
        ranges.forEach { boundaries.formUnion([$0.lowerBound, $0.upperBound]) }
        return boundaries.filter { $0 <= length }.sorted()
    }

    /// Whether `span` is a link written in brackets (`[text](…)`, `[text][label]`), whose text a bracket would end early
    /// or split into another link.
    private func opensBrackets(_ span: InlineSpan, text: [UInt16]) -> Bool {
        guard case .link(let link) = span.style else {
            return false
        }
        switch linkForm(link, span: span, text: text) {
        case .inline, .reference:
            return true
        case .autolink, .html:
            return false
        }
    }

    /// A heading or cell is one line: a line ending inside a piece written whole (raw HTML or a tag on two lines, joined
    /// from a paragraph) is a space there, as HTML and code read one anyway; left in, it would end the block.
    static func oneLine(_ markdown: String) -> String {
        guard markdown.contains(where: isLineEnding) else {
            return markdown
        }
        return String(markdown.map { isLineEnding($0) ? " " : $0 })
    }

    /// A Markdown line ending: not U+2028 and the like, which are text there.
    static func isLineEnding(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\r\n"
    }

    /// Generated text for a run ending at `end`, fitted to what's written after it: spaces typed before a line break
    /// would join it in the file, two of them making a soft break hard (but not inside a link's text, whose `](…)`
    /// comes between); and a `!` right before a link's `[` would make it an image.
    private func fitted(_ written: String, before end: Int, atoms: ArraySlice<Atom>, wrappers: WrapperIndex, text: [UInt16]) -> String {
        var written = written
        if let atom = atoms.first, atom.range.lowerBound == end, Self.startsWithLineEnding(atom.markdown),
           !wrappers.ending(at: end).contains(where: \.style.isLink) {
            while written.last == " " || written.last == "\t" {
                written.removeLast()
            }
        }
        // (Safe mode has escaped every `!` already.)
        if !safe, written.last == "!", opensBracket(at: end, atoms: atoms, wrappers: wrappers, text: text) {
            written.insert("\\", at: written.index(before: written.endIndex))
        }
        return written
    }

    /// The first character written at `offset`: a closing or opening delimiter there, an atom's first byte, or else the
    /// text's own character.
    private func writtenStart(at offset: Int, atoms: ArraySlice<Atom>, wrappers: WrapperIndex, text: [UInt16]) -> Character? {
        if let span = wrappers.ending(at: offset).first {
            return closing(span, text: text).first
        }
        if let span = wrappers.starting(at: offset).first {
            return opening(span, text: text).first
        }
        if let atom = atoms.first, atom.range.lowerBound == offset {
            // A bare link GFM wouldn't link after what's written before it is written as its fallback (`render`).
            if let fallback = atom.unlinkedFallback, let kind = atom.bareLink, offset > 0, !kind.starts(after: Self.character(text, offset - 1)) {
                return fallback.first
            }
            return atom.markdown.first
        }
        return Self.character(text, offset)
    }

    /// Whether what's written at `offset` starts with `[`: a link's opening, or an atom (a link's source) that does. Not
    /// a footnote's marker: cmark-gfm reads `![^1]` as `!` and the marker.
    private func opensBracket(at offset: Int, atoms: ArraySlice<Atom>, wrappers: WrapperIndex, text: [UInt16]) -> Bool {
        if let atom = atoms.first, atom.range.lowerBound == offset,
           atom.markdown.hasPrefix("[") || atom.unlinkedFallback?.hasPrefix("[") == true {
            return !startsMarker(at: offset)
        }
        return wrappers.starting(at: offset).contains { opening($0, text: text).hasPrefix("[") }
    }

    private func startsMarker(at offset: Int) -> Bool {
        spans.starting(at: offset).contains { if case .footnoteReference = $0.style { true } else { false } }
    }

    private static func startsWithLineEnding(_ markdown: String) -> Bool {
        markdown.drop { $0 == " " || $0 == "\t" }.first == "\n"
    }

    /// Wrappers indexed for a walk over them: which are open over each stretch between boundaries, and which
    /// start or end at an offset, each in the order given, which ties in nesting keep. Filtered whole for each stretch, a
    /// paragraph of thousands of styled lines took seconds to write.
    struct WrapperIndex {
        let spans: [InlineSpan]
        /// Indices into `spans`, by where each starts.
        let byStart: [Int]
        private let startingAt: [Int: [Int]]
        private let endingAt: [Int: [Int]]

        init(_ spans: [InlineSpan]) {
            self.spans = spans
            byStart = spans.indices.sorted { (spans[$0].range.lowerBound, $0) < (spans[$1].range.lowerBound, $1) }
            var startingAt: [Int: [Int]] = [:]
            var endingAt: [Int: [Int]] = [:]
            for (index, span) in spans.enumerated() {
                startingAt[span.range.lowerBound, default: []].append(index)
                endingAt[span.range.upperBound, default: []].append(index)
            }
            self.startingAt = startingAt
            self.endingAt = endingAt
        }

        func starting(at offset: Int) -> [InlineSpan] {
            (startingAt[offset] ?? []).map { spans[$0] }
        }

        func ending(at offset: Int) -> [InlineSpan] {
            (endingAt[offset] ?? []).map { spans[$0] }
        }
    }

    /// The wrappers over each stretch in turn (`WrapperIndex`), the stretches given in order and apart.
    struct WrapperWalk {
        let index: WrapperIndex
        private var next = 0
        /// The wrappers started so far that may still reach on, by index.
        private var live: [Int] = []

        init(index: WrapperIndex) {
            self.index = index
        }

        /// The wrappers starting at or before `start` and ending at or after `end`, in the order given.
        mutating func active(from start: Int, to end: Int) -> [InlineSpan] {
            while next < index.byStart.count, index.spans[index.byStart[next]].range.lowerBound <= start {
                live.append(index.byStart[next])
                next += 1
            }
            // Ending before this stretch does, a wrapper ends before every later one too.
            live.removeAll { index.spans[$0].range.upperBound < end }
            return live.sorted().map { index.spans[$0] }
        }
    }
}
