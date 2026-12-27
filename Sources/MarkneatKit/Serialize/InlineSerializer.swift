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
    /// The definitions of the document the content is written into, which a reference link's label must be among to be
    /// written as one; `nil` writes each as it is.
    let references: ReferenceTable?
    let lazySpans: LazySpanIndex

    init(content: InlineContent, context: Context, safe: Bool, references: ReferenceTable? = nil) {
        self.content = Self.joiningTouchingRuns(content)
        self.context = context
        self.safe = safe
        self.references = references
        lazySpans = LazySpanIndex(self.content.spans)
    }

    func markdown() -> String {
        let text = Array(content.text.utf16)
        let origins = safe ? [] : usableOrigins()
        let originsAt = Dictionary(origins.map { ($0.displayRange.lowerBound, $0) }, uniquingKeysWith: { first, _ in first })
        var atoms = origins.map { atom(for: $0, among: originsAt, text: text) }
        var wrappers: [InlineSpan] = []
        let holder = OriginHolder(origins)
        for span in content.spans where !holder.holds(span.range) {
            if let atom = atom(for: span, text: text) {
                atoms.append(atom)
            } else if let trimmed = trimmed(span, text: text) {
                wrappers.append(trimmed)
            }
        }
        atoms += typedAddresses(in: text, outside: origins)
        // Of atoms starting together, the longer first, and a marker or image after one over the same text, which holds it.
        atoms.sort {
            ($0.range.lowerBound, -$0.range.upperBound, $0.isHeldInCode ? 1 : 0)
                < ($1.range.lowerBound, -$1.range.upperBound, $1.isHeldInCode ? 1 : 0)
        }
        atoms = atoms.reduce(into: []) { kept, atom in
            // Atoms can't overlap; a later one inside an earlier one is part of it.
            if kept.last.map({ $0.range.upperBound <= atom.range.lowerBound }) ?? true {
                kept.append(atom)
            }
        }
        // A wrapper edge inside an atom moves out to the atom's edge, since an atom is written whole. The atoms lie apart
        // in order, so those a wrapper overlaps follow one another from the first ending past its start, and moving an
        // edge out to one's edge overlaps no other.
        wrappers = wrappers.map { span in
            var range = span.range
            var index = Self.firstAtom(of: atoms, endingAfter: range.lowerBound)
            while index < atoms.count, atoms[index].range.lowerBound < range.upperBound {
                let atom = atoms[index]
                if atom.range.overlaps(range) && !range.contains(atom.range) {
                    range = min(range.lowerBound, atom.range.lowerBound)..<max(range.upperBound, atom.range.upperBound)
                }
                index += 1
            }
            return InlineSpan(range, span.style)
        }
        let output = render(text: text, atoms: atoms, wrappers: wrappers)
        var markdown = output.text
        switch context {
        case .paragraph:
            // A soft break at either end would write a blank line, which ends the paragraph (and loosens a list); spaces
            // at its end mean nothing, and are left out. Only line endings are trimmed: a U+2028 there is text.
            markdown = MarkdownEscaper.protectLineStarts(markdown, keeping: output.interiorLines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            while let last = markdown.last, last == " " || last == "\t" || last == "\n" {
                markdown.removeLast()
            }
        case .heading:
            markdown = Self.oneLine(protectClosingHashes(markdown))
        case .tableCell:
            markdown = Self.oneLine(markdown.replacingOccurrences(of: "|", with: "\\|"))
        }
        return markdown
    }

    /// The first of `atoms`, apart and in order, that ends after `offset`, or their count.
    private static func firstAtom(of atoms: [Atom], endingAfter offset: Int) -> Int {
        var low = 0
        var high = atoms.count
        while low < high {
            let middle = (low + high) / 2
            (low, high) = atoms[middle].range.upperBound <= offset ? (middle + 1, high) : (low, middle)
        }
        return low
    }

    // MARK: Units

    /// A run written as one piece: an origin's source, a code span, an image, a footnote marker, a break, an autolink, or
    /// raw source.
    struct Atom {
        var range: Range<Int>
        var markdown: String
        /// For a bare URL, address, or `www.` link: what to write instead where GFM wouldn't link it as written, which
        /// only the Markdown written before it decides (`BareLink.starts(after:)`, and an open `[`), and which kind of bare
        /// link it is. With no fallback, its text is written there as any other.
        var unlinkedFallback: String?
        var bareLink: BareLink?
        /// Whether a `[` or `]` in its Markdown can be one Markdown reads (`OpenBrackets`): not a code span's, a break's,
        /// an image's, a footnote marker's (balanced), a `www.` link's, or raw source's.
        var holdsBrackets = false
        /// Whether it's one HTML's `<code>` over the same text writes inside itself (`htmlCode`): a marker or an image.
        var isHeldInCode = false
    }

    /// Markdown being written, and the lines that start inside an atom (raw HTML or a code span over two lines, an
    /// origin's link): those read as part of the paragraph already, and are left as they are (`protectLineStarts`).
    struct Output {
        var text = ""
        /// The line ends written so far.
        var lines = 0
        var interiorLines: Set<Int> = []
        var brackets = OpenBrackets()
        /// Whether the line being written holds nothing but blanks so far.
        var lineIsBlank = true

        mutating func write(_ piece: String, isAtom: Bool = false, holdsBrackets: Bool = true) {
            if holdsBrackets {
                brackets.note(piece)
            }
            let lastLine = piece.utf8.lastIndex(of: 10).map { piece.utf8[piece.utf8.index(after: $0)...] } ?? piece.utf8[...]
            let blank = lastLine.allSatisfy { $0 == 32 || $0 == 9 }
            lineIsBlank = blank && (lineIsBlank || piece.utf8.contains(10))
            if piece.contains("\n") {
                let characters = Array(piece)
                for (offset, character) in characters.enumerated() where character == "\n" {
                    lines += 1
                    if isAtom, offset < characters.count - 1 {
                        interiorLines.insert(lines)
                    }
                }
            }
            text += piece
        }
    }

    /// The atom an origin writes: its source, or, for a bare link whose text now runs on into what's written after it
    /// (text typed against its end, a space deleted), the link in a form that ends where it does.
    private func atom(for origin: InlineOrigin, among origins: [Int: InlineOrigin], text: [UInt16]) -> Atom {
        guard let (fallback, kind) = bareLinkFallback(for: origin, in: text) else {
            return Atom(range: origin.displayRange, markdown: origin.source, holdsBrackets: true)
        }
        // Written before other runs' sources, GFM reads exactly those bytes after it; otherwise text written afresh.
        let ends = if let following = writtenBytes(after: origin, kind: kind, among: origins, text: text) {
            Self.bareLink(origin, endsBefore: following)
        } else {
            endsBareLink(origin.displayRange, in: text)
        }
        guard ends else {
            return Atom(range: origin.displayRange, markdown: fallback)
        }
        return Atom(range: origin.displayRange, markdown: origin.source, unlinkedFallback: fallback, bareLink: kind)
    }

    /// What's written right after `origin`, a bare link of `kind`, as far as it could take it in: up to a blank or `<`
    /// (for an address, to the first byte no address holds), and no more than a few hundred bytes, past which it's
    /// taken to run on. The sources of the runs after it, each as it's written (a bare link there in its fallback, where
    /// the one before keeps it from starting); `nil` where text written afresh comes first.
    private func writtenBytes(after origin: InlineOrigin, kind: BareLink, among origins: [Int: InlineOrigin], text: [UInt16]) -> [UInt8]? {
        let stops: (UInt8) -> Bool = switch kind {
        case .address:
            // (An escape or entity there may write one of those.)
            { byte in !(byte.isASCIIAlphanumeric || [0x2E, 0x2D, 0x5F, 0x40, 0x5C, 0x26].contains(byte)) }
        case .url, .www:
            { byte in [0x20, 0x09, 0x0A, 0x0D, 0x3C].contains(byte) }
        }
        var bytes: [UInt8] = []
        var end = origin.displayRange.upperBound
        var last = origin.source.last
        while end < text.count, bytes.count < 512 {
            guard let next = origins[end] else {
                return nil
            }
            var written = next.source
            if let (fallback, kind) = bareLinkFallback(for: next, in: text), !kind.starts(after: last) {
                written = fallback
            }
            if let stop = written.utf8.firstIndex(where: stops) {
                return bytes + written.utf8[..<stop]
            }
            bytes += written.utf8
            last = written.last ?? last
            end = next.displayRange.upperBound
        }
        return bytes
    }

    /// Whether the word `written` ends in already starts an address (`https://`, `www.`), which a URL or `www.` link
    /// written right after it would read as more of.
    static func endsInAddressStart(_ written: String) -> Bool {
        // (As far back as an address's start could be: a long run of text without blanks holds none GFM would join.)
        var word: [Character] = []
        for character in written.reversed() {
            guard !character.isWhitespace, character != "<", word.count < 256 else {
                break
            }
            word.append(character)
        }
        let start = String(word.reversed())
        return start.contains("://") || start.lowercased().hasPrefix("www.")
    }

    /// Whether GFM, reading a bare link's source with `following` written right after it, ends the link where the
    /// source does.
    private static func bareLink(_ origin: InlineOrigin, endsBefore following: [UInt8]) -> Bool {
        guard !following.isEmpty else {
            return true
        }
        let read = InlineParser.parse(Array(origin.source.utf8) + following, references: ReferenceTable())
        return read.spans.contains { $0.range == 0..<origin.displayRange.count && $0.style.isLink }
    }

    private func atom(for span: InlineSpan, text: [UInt16]) -> Atom? {
        let string = Self.string(text, span.range)
        switch span.style {
        case .softBreak:
            // Ending a line that holds nothing (the text between two breaks deleted), it would write a blank line,
            // which ends the paragraph.
            if startsBlankLine(span, in: text) {
                return Atom(range: span.range, markdown: "")
            }
            return Atom(range: span.range, markdown: context == .paragraph ? "\n" : " ")
        case .hardBreak(let style):
            // With nothing after it but blanks, the block ends there: a backslash would show, and spaces would be
            // nothing. A `<br>` holds the line the view shows after it, unless the paragraph shows nothing else: then
            // it's a blank line, where a lone `<br>` would read as an HTML block.
            if onlyBlanks(after: span.range.upperBound, in: text) {
                if showsOnlyBreaks {
                    return Atom(range: span.range, markdown: "")
                }
                if case .html = style {
                    return Atom(range: span.range, markdown: hardBreak(style))
                }
                return Atom(range: span.range, markdown: "<br>")
            }
            if style == .spaces, startsBlankLine(span, in: text) {
                // Alone on its line (the text before it deleted), two spaces would make a blank line, which ends the
                // paragraph; a backslash keeps the empty line the view shows.
                return Atom(range: span.range, markdown: context == .paragraph ? "\\\n" : "<br>")
            }
            return Atom(range: span.range, markdown: hardBreak(style))
        case .image(let image):
            return Atom(range: span.range, markdown: Self.image(image, safe: safe), isHeldInCode: true)
        case .footnoteReference(let label):
            return Atom(range: span.range, markdown: Self.footnoteReference(label), isHeldInCode: true)
        case .code(let backticks):
            if backticks == 0 {
                // In a link's text, a bracket would end it; a link over part of it is written around all of it.
                return Atom(range: span.range, markdown: htmlCode(span.range, text: text, inLinkText: spans.overlapsLink(span.range)))
            }
            return Atom(range: span.range, markdown: Self.code(string, backticks: backticks))
        case .raw:
            return Atom(range: span.range, markdown: string)
        case .link(let link) where !safe && link.form == .autolink && string.hasPrefix("www.") && "http://" + string == link.destination:
            // A bare `www.` link: GFM links the text again as written, escapes and all would break it. Where it wouldn't
            // link it, or would take what follows into it, it's written as an inline link.
            let inline = Self.linkHoldingAnywhere(string, destination: link.destination)
            guard endsBareLink(span.range, in: text) else {
                return Atom(range: span.range, markdown: inline)
            }
            return Atom(range: span.range, markdown: string, unlinkedFallback: inline, bareLink: .www)
        case .link(let link) where linkForm(link, span: span, text: text) == .autolink:
            // `<…>` holds its text as it is: a backslash there is part of the address, not an escape.
            return Atom(range: span.range, markdown: "<" + string + ">")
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

    /// An HTML style's opening and closing tags: `tag` is the opening tag as written when it has attributes, or else
    /// the tag's name.
    static func htmlTags(_ tag: String) -> (open: String, close: String) {
        guard tag.hasPrefix("<") else {
            return ("<\(tag)>", "</\(tag)>")
        }
        let name = tag.dropFirst().prefix { !$0.isWhitespace && $0 != ">" && $0 != "/" }
        return (tag, "</\(name)>")
    }

    /// A paragraph writing nothing but its breaks: blanks under nothing but breaks and emphasis, which `trimmed` drops
    /// over blanks. It's a blank line, which writes none of the breaks, since a lone `<br>` reads as an HTML block. A
    /// code span or link of spaces is something, whose break would be dropped unseen, and a heading or cell holds a `<br>`.
    var showsOnlyBreaks: Bool {
        context == .paragraph
            && content.text.utf16.allSatisfy { Self.isSpace($0) || $0 == 10 || $0 == 13 }
            && content.spans.allSatisfy { span in
                switch span.style {
                case .hardBreak, .softBreak:
                    true
                default:
                    span.style.isEmphasisLike
                }
            }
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

    static func character(_ text: [UInt16], _ index: Int) -> Character? {
        String(decoding: text[index..<(index + 1)], as: UTF16.self).first
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit == 32 || unit == 9 || unit == 0x2028
    }
}

extension InlineStyle {
    var isLink: Bool {
        if case .link = self {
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

private extension UInt8 {
    var isASCIIAlphanumeric: Bool {
        (0x30...0x39).contains(self) || (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self)
    }
}
