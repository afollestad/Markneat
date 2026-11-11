import Foundation

/// Writes `InlineContent` as Markdown.
///
/// Runs with a usable origin are written as their exact source, so editing one word of a paragraph leaves the rest of
/// it byte-for-byte as it was. Everything else is generated: style spans become delimiters (re-nested where spans
/// overlap) and plain text is escaped just enough not to read as syntax. In `safe` mode, the fallback when generated
/// Markdown doesn't read back as the content (`ReparseVerifier`), origins are ignored, every punctuation mark is
/// escaped, and emphasis is written as HTML tags, which no neighboring character can break.
struct InlineSerializer {
    enum Context {
        case paragraph
        /// One line, with no line breaks to write.
        case heading
        /// One line, with every `|` escaped.
        case tableCell
    }

    let content: InlineContent
    let context: Context
    let safe: Bool

    func markdown() -> String {
        let text = Array(content.text.utf16)
        let origins = safe ? [] : usableOrigins()
        var atoms = origins.map { Atom(range: $0.displayRange, markdown: $0.source) }
        var wrappers: [InlineSpan] = []
        for span in content.spans where !origins.contains(where: { $0.displayRange.contains(span.range) }) {
            if let atom = atom(for: span, text: text) {
                atoms.append(atom)
            } else if let trimmed = trimmed(span, text: text) {
                wrappers.append(trimmed)
            }
        }
        atoms.sort { $0.range.lowerBound < $1.range.lowerBound }
        atoms = atoms.reduce(into: []) { kept, atom in
            // Atoms can't overlap; a later one inside an earlier one is part of it.
            if kept.last.map({ $0.range.upperBound <= atom.range.lowerBound }) ?? true {
                kept.append(atom)
            }
        }
        // A wrapper edge inside an atom moves out to the atom's edge, since an atom is written whole.
        wrappers = wrappers.map { span in
            var range = span.range
            for atom in atoms where atom.range.overlaps(range) && !range.contains(atom.range) {
                range = min(range.lowerBound, atom.range.lowerBound)..<max(range.upperBound, atom.range.upperBound)
            }
            return InlineSpan(range, span.style)
        }
        var markdown = render(text: text, atoms: atoms, wrappers: wrappers)
        switch context {
        case .paragraph:
            // A soft break at either end would write a blank line, which ends the paragraph (and loosens a list).
            markdown = MarkdownEscaper.protectLineStarts(markdown).trimmingCharacters(in: .newlines)
        case .heading:
            markdown = protectClosingHashes(markdown)
        case .tableCell:
            markdown = markdown.replacingOccurrences(of: "|", with: "\\|")
        }
        return markdown
    }

    // MARK: Units

    /// A run written as one piece: an origin's source, a code span, an image, a break, or raw source.
    struct Atom {
        var range: Range<Int>
        var markdown: String
    }

    /// Origins whose source still describes their display text: no span may cross one's edge.
    private func usableOrigins() -> [InlineOrigin] {
        content.origins.filter { origin in
            !origin.displayRange.isEmpty && content.spans.allSatisfy { span in
                let range = span.range
                return !range.overlaps(origin.displayRange) || origin.displayRange.contains(range)
                    || (range.contains(origin.displayRange) && !span.style.isCode)
            }
        }
    }

    private func atom(for span: InlineSpan, text: [UInt16]) -> Atom? {
        let string = Self.string(text, span.range)
        switch span.style {
        case .softBreak:
            return Atom(range: span.range, markdown: context == .paragraph ? "\n" : " ")
        case .hardBreak(let style):
            // A break ending the text isn't one: CommonMark would show its backslash.
            guard span.range.upperBound < text.count else {
                return Atom(range: span.range, markdown: "")
            }
            return Atom(range: span.range, markdown: hardBreak(style))
        case .image(let image):
            return Atom(range: span.range, markdown: Self.image(image, safe: safe))
        case .code(let backticks):
            return Atom(range: span.range, markdown: Self.code(string, backticks: backticks))
        case .raw:
            return Atom(range: span.range, markdown: string)
        case .link(let link) where !safe && link.form == .autolink && "http://" + string == link.destination:
            // A bare `www.` link: GFM links the text again as written, escapes and all would break it.
            return Atom(range: span.range, markdown: string)
        case .strong, .emphasis, .strikethrough, .underline, .link:
            return nil
        }
    }

    /// `span` without leading or trailing whitespace inside it, which would keep its delimiters from counting.
    private func trimmed(_ span: InlineSpan, text: [UInt16]) -> InlineSpan? {
        guard span.style.isEmphasisLike else {
            return span.range.isEmpty ? nil : span
        }
        var range = span.range
        while !range.isEmpty, Self.isSpace(text[range.lowerBound]) {
            range = (range.lowerBound + 1)..<range.upperBound
        }
        while !range.isEmpty, Self.isSpace(text[range.upperBound - 1]) {
            range = range.lowerBound..<(range.upperBound - 1)
        }
        return range.isEmpty ? nil : InlineSpan(range, span.style)
    }

    // MARK: Rendering

    /// Walks the text between every boundary, closing and reopening wrappers so their delimiters nest properly.
    private func render(text: [UInt16], atoms: [Atom], wrappers: [InlineSpan]) -> String {
        var boundaries = Set([0, text.count])
        atoms.forEach { boundaries.formUnion([$0.range.lowerBound, $0.range.upperBound]) }
        wrappers.forEach { boundaries.formUnion([$0.range.lowerBound, $0.range.upperBound]) }
        let points = boundaries.filter { $0 <= text.count }.sorted()
        var output = ""
        var open: [InlineSpan] = []
        var atomIndex = 0
        for (start, end) in zip(points, points.dropFirst()) {
            let active = wrappers.filter { $0.range.lowerBound <= start && $0.range.upperBound >= end }
            // Close from the innermost out to the first wrapper that isn't active anymore, then reopen what still is.
            if let firstEnded = open.firstIndex(where: { span in !active.contains { $0 == span } }) {
                for span in open[firstEnded...].reversed() {
                    output += closing(span, text: text)
                }
                open.removeSubrange(firstEnded...)
            }
            // Longer spans open first, so they enclose the shorter ones they overlap; of equal ones, links go inside,
            // since an autolink's brackets can hold nothing but its URL.
            let starting = active.filter { span in !open.contains { $0 == span } }
                .sorted { ($0.range.upperBound, $0.style.isLink ? 0 : 1) > ($1.range.upperBound, $1.style.isLink ? 0 : 1) }
            for span in starting {
                output += opening(span, text: text)
                open.append(span)
            }
            while atomIndex < atoms.count, atoms[atomIndex].range.upperBound <= start {
                atomIndex += 1
            }
            if atomIndex < atoms.count, atoms[atomIndex].range.lowerBound == start {
                output += atoms[atomIndex].markdown
            } else if atomIndex >= atoms.count || atoms[atomIndex].range.lowerBound >= end {
                let before = start > 0 ? Self.character(text, start - 1) : nil
                let after = end < text.count ? Self.character(text, end) : nil
                output += MarkdownEscaper.escapeInline(Substring(Self.string(text, start..<end)), before: before, after: after, safe: safe)
            }
        }
        for span in open.reversed() {
            output += closing(span, text: text)
        }
        return output
    }

    private func hardBreak(_ style: HardBreakStyle) -> String {
        guard context == .paragraph else {
            return "<br>"
        }
        switch style {
        case .backslash:
            return "\\\n"
        case .spaces:
            return "  \n"
        case .html(let tag):
            return tag
        }
    }

    /// A heading's text can't end in a run of `#`s after a space, which ATX reads as a closing sequence.
    private func protectClosingHashes(_ markdown: String) -> String {
        let hashes = markdown.reversed().prefix { $0 == "#" }.count
        guard hashes > 0 else {
            return markdown
        }
        let head = markdown.dropLast(hashes)
        guard head.isEmpty || head.last == " " || head.last == "\t" else {
            return markdown
        }
        return head + "\\" + markdown.suffix(hashes)
    }

    static func string(_ text: [UInt16], _ range: Range<Int>) -> String {
        String(decoding: text[range], as: UTF16.self)
    }

    private static func character(_ text: [UInt16], _ index: Int) -> Character? {
        String(decoding: text[index..<(index + 1)], as: UTF16.self).first
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit == 32 || unit == 9 || unit == 0x2028
    }
}

private extension InlineStyle {
    var isLink: Bool {
        if case .link = self {
            return true
        }
        return false
    }

    var isCode: Bool {
        if case .code = self {
            return true
        }
        return false
    }

    var isEmphasisLike: Bool {
        switch self {
        case .strong, .emphasis, .strikethrough, .underline:
            true
        default:
            false
        }
    }
}
