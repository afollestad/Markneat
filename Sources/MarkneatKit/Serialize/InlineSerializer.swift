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

    // MARK: Units

    /// A run written as one piece: an origin's source, a code span, an image, a break, an autolink, or raw source.
    struct Atom {
        var range: Range<Int>
        var markdown: String
        /// For a bare URL, address, or `www.` link: what to write instead where GFM wouldn't link it as written, which
        /// only the Markdown written before it decides (`BareLink.starts(after:)`, and an open `[`), and which kind of bare
        /// link it is.
        var unlinkedFallback: String?
        var bareLink: BareLink?
        /// Whether a `[` or `]` in its Markdown can be one Markdown reads (`OpenBrackets`): not a
        /// code span's, a break's, an image's, a `www.` link's, or raw source's.
        var holdsBrackets = false
    }

    /// Markdown being written, and the lines that start inside an atom (raw HTML or a code span over two lines, an
    /// origin's link): those read as part of the paragraph already, and are left as they are (`protectLineStarts`).
    private struct Output {
        var text = ""
        /// The line ends written so far.
        var lines = 0
        var interiorLines: Set<Int> = []
        var brackets = OpenBrackets()

        mutating func write(_ piece: String, isAtom: Bool = false, holdsBrackets: Bool = true) {
            if holdsBrackets {
                brackets.note(piece)
            }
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
    private static func endsInAddressStart(_ written: String) -> Bool {
        // (As far back as an address's start could be: a long run of text without blanks holds none GFM would join.)
        var word: [Character] = []
        for character in written.reversed() {
            guard !character.isWhitespace, word.count < 256 else {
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
            return Atom(range: span.range, markdown: Self.image(image, safe: safe))
        case .code(let backticks):
            // In a link's text, a bracket would end it; a link over part of it is written around all of it.
            let inLinkText = content.spans.contains { other in
                guard case .link = other.style else {
                    return false
                }
                return other.range.overlaps(span.range)
            }
            return Atom(range: span.range, markdown: Self.code(string, backticks: backticks, inLinkText: inLinkText))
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

    // MARK: Rendering

    /// Walks the text between every boundary, closing and reopening wrappers so their delimiters nest properly.
    private func render(text: [UInt16], atoms: [Atom], wrappers: [InlineSpan]) -> Output {
        var boundaries = Set([0, text.count])
        atoms.forEach { boundaries.formUnion([$0.range.lowerBound, $0.range.upperBound]) }
        wrappers.forEach { boundaries.formUnion([$0.range.lowerBound, $0.range.upperBound]) }
        let points = boundaries.filter { $0 <= text.count }.sorted()
        // A paragraph opening with `[` could be a link definition, whose label can run over lines, if a `]:` closed it.
        let opensWithBracket = text.first { $0 != 0x20 && $0 != 0x09 } == UInt16(UInt8(ascii: "["))
        var output = Output()
        var open: [InlineSpan] = []
        var atomIndex = 0
        for (start, end) in zip(points, points.dropFirst()) {
            let active = wrappers.filter { $0.range.lowerBound <= start && $0.range.upperBound >= end }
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
            while atomIndex < atoms.count, atoms[atomIndex].range.upperBound <= start {
                atomIndex += 1
            }
            if atomIndex < atoms.count, atoms[atomIndex].range.lowerBound == start {
                let atom = atoms[atomIndex]
                let isLinked = atom.bareLink.map { kind in
                    kind.starts(after: output.text.last) && (kind.linksInBrackets || !output.brackets.blockBareLinks)
                        && (kind == .address || !Self.endsInAddressStart(output.text))
                } ?? true
                output.write(isLinked ? atom.markdown : atom.unlinkedFallback ?? atom.markdown, isAtom: true, holdsBrackets: atom.holdsBrackets)
            } else if atomIndex >= atoms.count || atoms[atomIndex].range.lowerBound >= end {
                let before = start > 0 ? Self.character(text, start - 1) : nil
                let after = end < text.count ? writtenStart(at: end, atoms: atoms[atomIndex...], wrappers: wrappers, text: text) : nil
                let escaped = MarkdownEscaper.escapeInline(
                    Substring(Self.string(text, start..<end)),
                    before: before,
                    after: after,
                    safe: safe,
                    definable: opensWithBracket,
                    inLinkText: open.contains { opensBrackets($0, text: text) }
                )
                output.write(fitted(escaped, before: end, atoms: atoms[atomIndex...], wrappers: wrappers, text: text))
            }
        }
        for span in open.reversed() {
            output.write(closing(span, text: text))
        }
        return output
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
    private static func oneLine(_ markdown: String) -> String {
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
    private func fitted(_ written: String, before end: Int, atoms: ArraySlice<Atom>, wrappers: [InlineSpan], text: [UInt16]) -> String {
        var written = written
        if let atom = atoms.first, atom.range.lowerBound == end, Self.startsWithLineEnding(atom.markdown),
           !wrappers.contains(where: { $0.range.upperBound == end && $0.style.isLink }) {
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
    private func writtenStart(at offset: Int, atoms: ArraySlice<Atom>, wrappers: [InlineSpan], text: [UInt16]) -> Character? {
        if let span = wrappers.first(where: { $0.range.upperBound == offset }) {
            return closing(span, text: text).first
        }
        if let span = wrappers.first(where: { $0.range.lowerBound == offset }) {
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

    /// Whether what's written at `offset` starts with `[`: a link's opening, or an atom (a link's source) that does.
    private func opensBracket(at offset: Int, atoms: ArraySlice<Atom>, wrappers: [InlineSpan], text: [UInt16]) -> Bool {
        if let atom = atoms.first, atom.range.lowerBound == offset,
           atom.markdown.hasPrefix("[") || atom.unlinkedFallback?.hasPrefix("[") == true {
            return true
        }
        return wrappers.contains { $0.range.lowerBound == offset && opening($0, text: text).hasPrefix("[") }
    }

    private static func startsWithLineEnding(_ markdown: String) -> Bool {
        markdown.drop { $0 == " " || $0 == "\t" }.first == "\n"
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

    private static func character(_ text: [UInt16], _ index: Int) -> Character? {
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
