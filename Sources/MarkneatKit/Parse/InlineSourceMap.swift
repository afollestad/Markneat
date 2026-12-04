import Foundation

/// Inline text against its content: each top-level run's displayed characters matched, in order, to the content
/// characters that show them, the run's markup passed over. What carries a caret between the rendered view and the
/// source for a paragraph, a heading or a table cell (`MarkdownDocument+SourcePositions.swift`).
struct InlineSourceMap {
    let display: [Scalar]
    /// The content as cmark parsed it, which the origins are cut from (a NUL as U+FFFD, `CMarkInput`); its offsets are
    /// taken to and from the content as written at each method's edge.
    let content: [Scalar]
    let contentLength: Int
    private let input: CMarkInput
    /// The origins' display ranges against the content scalars their source covers, in order (the origins partition
    /// the content). Without origins, the whole text is one run.
    let runs: [Run]
    /// For each display scalar, the content scalars it was matched to (one, or a whole character reference, a `<br>`, an
    /// `<img>`, a footnote's `[^label]`), or `nil` where none was.
    let matches: [Range<Int>?]
    let spans: [InlineSpan]

    struct Scalar {
        let value: UInt32
        /// Its offset in UTF-16 units (display) or UTF-8 bytes (content).
        let offset: Int
    }

    struct Run {
        let display: Range<Int>
        let content: Range<Int>
    }

    init(_ inline: InlineContent, content written: [UInt8]) {
        input = CMarkInput(written)
        let bytes = input.bytes
        display = Self.scalars(ofUTF16: Array(inline.text.utf16))
        content = Self.scalars(ofUTF8: bytes)
        contentLength = bytes.count
        runs = Self.runs(of: inline, display: display, content: content)
        spans = inline.spans
        var matches = [Range<Int>?](repeating: nil, count: display.count)
        let markup = Markup(
            tagEnds: InlineTagScanner.tagEnds(in: content.map(\.value)),
            linkEnds: Self.linkEnds(of: inline.spans, in: display),
            markers: Self.markers(of: inline.spans, in: display)
        )
        for run in runs {
            Self.align(run, display: display, content: content, markup: markup, into: &matches)
        }
        self.matches = matches
    }

    /// The content byte (as written) the display offset (UTF-16) stands at: a run's first character maps to the run's
    /// start, before its opening markup; any other to its matched character.
    func content(ofDisplay offset: Int) -> Int {
        input.writtenOffset(of: parsedContent(ofDisplay: offset))
    }

    private func parsedContent(ofDisplay offset: Int) -> Int {
        guard let index = display.firstIndex(where: { $0.offset >= offset }),
              let run = runs.first(where: { $0.display.contains(index) }) else {
            return contentLength
        }
        if index == run.display.lowerBound {
            return byte(ofScalar: run.content.lowerBound)
        }
        if let match = matches[index] {
            return content[match.lowerBound].offset
        }
        // Unmatched: just past the last character before it that was.
        let previous = (run.display.lowerBound..<index).reversed().first { matches[$0] != nil }
        return previous.flatMap { matches[$0] }.map { byte(ofScalar: $0.upperBound) } ?? byte(ofScalar: run.content.lowerBound)
    }

    /// The display offset (UTF-16) content byte `written` (as written) stands at: before the first character matched at
    /// or after it in its run, or at the run's end when it's in the run's closing markup.
    func display(ofContent written: Int) -> Int {
        let byte = input.offset(ofWritten: written)
        let scalar = content.firstIndex { $0.offset >= byte } ?? content.count
        guard let run = runs.first(where: { $0.content.contains(scalar) }) else {
            return displayOffset(ofScalar: display.count)
        }
        if scalar == run.content.lowerBound {
            return displayOffset(ofScalar: run.display.lowerBound)
        }
        let after = run.display.first { (matches[$0]?.lowerBound ?? -1) >= scalar }
        return displayOffset(ofScalar: after ?? run.display.upperBound)
    }

    /// Whether content byte `written` (as written) is inside what the display character ending at display offset
    /// `offset` was matched to, past its start (a reference's name, a `<br>`'s letters): that character's markup, not a
    /// link's ending there. Not an image's or a footnote marker's, which is its own.
    func isInsideCharacter(before offset: Int, at written: Int) -> Bool {
        guard let index = display.lastIndex(where: { $0.offset < offset }), display[index].value != 0xFFFC, let match = matches[index] else {
            return false
        }
        let byte = input.offset(ofWritten: written)
        let scalar = content.firstIndex { $0.offset >= byte } ?? content.count
        return scalar > match.lowerBound && scalar < match.upperBound
    }

    /// The display range of the run holding content byte `written` (as written).
    func runDisplay(ofContent written: Int) -> Range<Int>? {
        let byte = input.offset(ofWritten: written)
        let scalar = content.firstIndex { $0.offset >= byte } ?? content.count
        return runs.first { $0.content.contains(scalar) }.map {
            displayOffset(ofScalar: $0.display.lowerBound)..<displayOffset(ofScalar: $0.display.upperBound)
        }
    }

    private func byte(ofScalar index: Int) -> Int {
        index < content.count ? content[index].offset : contentLength
    }

    private func displayOffset(ofScalar index: Int) -> Int {
        if index < display.count {
            return display[index].offset
        }
        return display.last.map { $0.offset + ($0.value > 0xFFFF ? 2 : 1) } ?? 0
    }

    /// What in the content shows nothing, which matching passes over whole.
    private struct Markup {
        /// For each content scalar, just past the `>` of the HTML tag whose `<` it is, or 0.
        let tagEnds: [Int]
        /// The display scalars links or images written in Markdown end right before, and how many (an image ending a
        /// link's text): each one's `](…)`, `][…]` or `]` comes before the content showing them.
        let linkEnds: [Int: Int]
        /// The display scalars that are footnote markers, each matched to its `[^label]` whole rather than through
        /// `linkEnds`: skipping a link's markup after one would take a marker right after it (`[^1][^2]`) as its label.
        let markers: Set<Int>
    }

    /// Each origin's display range and the content bytes its source covers, as scalar ranges, found in one pass: both
    /// advance in order.
    private static func runs(of inline: InlineContent, display: [Scalar], content: [Scalar]) -> [Run] {
        guard !inline.origins.isEmpty else {
            return [Run(display: 0..<display.count, content: 0..<content.count)]
        }
        var runs: [Run] = []
        var byte = 0
        var displayCursor = 0
        var contentCursor = 0
        func advance(_ cursor: inout Int, in scalars: [Scalar], to offset: Int) {
            while cursor < scalars.count, scalars[cursor].offset < offset {
                cursor += 1
            }
        }
        for origin in inline.origins {
            advance(&displayCursor, in: display, to: origin.displayRange.lowerBound)
            advance(&contentCursor, in: content, to: byte)
            let displayStart = displayCursor
            let contentStart = contentCursor
            byte += origin.source.utf8.count
            advance(&displayCursor, in: display, to: origin.displayRange.upperBound)
            advance(&contentCursor, in: content, to: byte)
            runs.append(Run(display: displayStart..<displayCursor, content: contentStart..<contentCursor))
        }
        return runs
    }

    /// Matches each display character of `run` to the next content character that could have shown it, in order,
    /// looking a bounded way ahead: markup in between is passed over, HTML tags and a link's destination whole
    /// (`Markup`), so text never matches letters of a tag before it (`<a href="https://…">the page</a>`'s `t`) or of a
    /// link before it (`*See [docs](https://example.com).*`'s `.`). A tag is matched only by an image or a line break it
    /// shows, or by a `<` showing it as text (code, a tag Markneat leaves as text) (`showsTag(at:from:in:display:content:)`);
    /// a character reference, by the character it stands for, whole (`10&nbsp;bytes`'s `b` isn't `nbsp`'s), unless the
    /// text shows it as it's written (code); a footnote's `[^label]`, by its marker alone, whole. A character with no
    /// match stays unmatched without moving the search.
    private static func align(_ run: Run, display: [Scalar], content: [Scalar], markup: Markup, into matches: inout [Range<Int>?]) {
        var cursor = run.content.lowerBound
        for index in run.display {
            // Only for links ending in this run: one ending the run before it (a link of its own) left its markup there.
            for _ in 0..<(index > run.display.lowerBound ? markup.linkEnds[index] ?? 0 : 0) {
                cursor = pastLinkMarkup(from: cursor, before: min(run.content.upperBound, cursor + 4_096), in: content)
            }
            let shown = display[index].value
            let isMarker = markup.markers.contains(index)
            let limit = min(run.content.upperBound, cursor + 4_096)
            var candidate = cursor
            var next: Int?
            while candidate < limit {
                if isMarker, let end = markerEnd(at: candidate, before: limit, in: content) {
                    next = end
                    break
                } else if case let tagEnd = markup.tagEnds[candidate], tagEnd > 0 {
                    if shown == 0xFFFC && !isMarker && isTag(at: candidate, named: "img", in: content)
                        || shown == 0x2028 && isTag(at: candidate, named: "br", in: content)
                        || shown == 0x3C && showsTag(at: candidate, from: index, in: run, display: display, content: content) {
                        next = shown == 0x3C ? candidate + 1 : tagEnd
                        break
                    }
                    candidate = tagEnd
                } else if !isMarker, content[candidate].value == 0x26, let end = referenceEnd(at: candidate, before: limit, in: content),
                          !showsAsWritten(candidate..<end, from: index, in: run, display: display, content: content) {
                    next = end
                    break
                } else if !isMarker, shows(shown, content[candidate].value) {
                    next = candidate + 1
                    break
                } else {
                    candidate += 1
                }
            }
            if let next {
                matches[index] = candidate..<next
                cursor = next
            }
        }
    }

    /// The display scalars right after each link or image written in Markdown (not HTML, not an autolink, whose
    /// markup is a tag or `>`).
    private static func linkEnds(of spans: [InlineSpan], in display: [Scalar]) -> [Int: Int] {
        var ends: [Int: Int] = [:]
        for span in spans {
            let markdown: Bool
            switch span.style {
            case .link(let link):
                switch link.form {
                case .inline, .reference:
                    markdown = true
                case .autolink, .html:
                    markdown = false
                }
            case .image(let image):
                markdown = image.htmlTag == nil
            default:
                markdown = false
            }
            guard markdown else {
                continue
            }
            // The first display scalar at or past the span's end, by binary search over offsets in order.
            var (low, high) = (0, display.count)
            while low < high {
                let middle = (low + high) / 2
                (low, high) = display[middle].offset < span.range.upperBound ? (middle + 1, high) : (low, middle)
            }
            ends[low, default: 0] += 1
        }
        return ends
    }

    /// The display scalars footnote markers show as.
    private static func markers(of spans: [InlineSpan], in display: [Scalar]) -> Set<Int> {
        var markers: Set<Int> = []
        for span in spans {
            guard case .footnoteReference = span.style else {
                continue
            }
            // The display scalar at the span's start, by binary search over offsets in order.
            var (low, high) = (0, display.count)
            while low < high {
                let middle = (low + high) / 2
                (low, high) = display[middle].offset < span.range.lowerBound ? (middle + 1, high) : (low, middle)
            }
            markers.insert(low)
        }
        return markers
    }

    /// Just past the `]` closing the `[^label]` whose `[` is content scalar `start`, before `limit`, or `nil`. A label
    /// cmark-gfm defines holds no `]`, escaped or not.
    private static func markerEnd(at start: Int, before limit: Int, in content: [Scalar]) -> Int? {
        guard start + 2 < limit, content[start].value == 0x5B, content[start + 1].value == 0x5E else {
            return nil
        }
        let end = content[(start + 2)..<limit].firstIndex { $0.value == 0x5D }
        return end.map { $0 + 1 }
    }

    /// Past the Markdown a link's or image's text ends with, from `start`: its first `]` not escaped, then a destination
    /// and title in balanced parentheses (a title's quotes opening only after a blank), or a label in brackets; `start`
    /// where there's no `]` before `limit`, and just past the `]` where the rest isn't closed by then.
    private static func pastLinkMarkup(from start: Int, before limit: Int, in content: [Scalar]) -> Int {
        var index = start
        while index < limit, content[index].value != 0x5D {
            index += content[index].value == 0x5C ? 2 : 1
        }
        guard index < limit else {
            return start
        }
        index += 1
        guard index < limit, [0x28, 0x5B].contains(content[index].value) else {
            return index
        }
        let closing: UInt32 = content[index].value == 0x28 ? 0x29 : 0x5D
        var depth = 0
        var quote: UInt32?
        var end = index
        while end < limit {
            let value = content[end].value
            if let open = quote {
                quote = value == open ? nil : open
            } else if value == 0x22 || value == 0x27, [0x20, 0x09, 0x0A].contains(content[end - 1].value) {
                quote = value
            } else if value == content[index].value {
                depth += 1
            } else if value == closing {
                depth -= 1
                if depth == 0 {
                    return end + 1
                }
            }
            end += value == 0x5C ? 2 : 1
        }
        return index
    }

    /// Whether the tag whose `<` is content scalar `tag` shows as text from display scalar `index` on: its name (and a
    /// closing tag's `/`) and what ends it follow there, as they don't when the `<` shown is a later one's (`<b>\<div>`
    /// shows `<div>`).
    private static func showsTag(at tag: Int, from index: Int, in run: Run, display: [Scalar], content: [Scalar]) -> Bool {
        var offset = 1
        while tag + offset < content.count, case let scalar = content[tag + offset].value,
              scalar == 0x2F || scalar == 0x2D || (0x30...0x39).contains(scalar) || (0x41...0x5A).contains(scalar) || (0x61...0x7A).contains(scalar) {
            guard index + offset < run.display.upperBound, display[index + offset].value == scalar else {
                return false
            }
            offset += 1
        }
        // What ends the name shows too, `<b>` before a shown `<br>` isn't it, unless the run ends there (a soft break).
        guard tag + offset < content.count else {
            return false
        }
        return index + offset == run.display.upperBound || shows(display[index + offset].value, content[tag + offset].value)
    }

    /// Whether the tag whose `<` is content scalar `tag` opens `name` (lowercase letters), in any case: an `<img>` shows an
    /// image, a `<br>` a line break.
    private static func isTag(at tag: Int, named name: String, in content: [Scalar]) -> Bool {
        let letters = name.unicodeScalars.map(\.value)
        guard tag + letters.count + 1 < content.count else {
            return false
        }
        return letters.indices.allSatisfy { content[tag + 1 + $0].value | 0x20 == letters[$0] }
            && [0x20, 0x09, 0x0A, 0x2F, 0x3E].contains(content[tag + 1 + letters.count].value)
    }

    /// Just past the `;` of the character reference (`&name;`, `&#n;`, `&#xh;`) whose `&` is content scalar `start`,
    /// before `limit`, or `nil`.
    private static func referenceEnd(at start: Int, before limit: Int, in content: [Scalar]) -> Int? {
        var index = start + 1
        // A number's `#`; its `x` and hex digits read as a name's letters.
        if index < limit, content[index].value == 0x23 {
            index += 1
        }
        let name = index
        while index < limit, index - name < 32, case let scalar = content[index].value,
              (0x30...0x39).contains(scalar) || (0x41...0x5A).contains(scalar) || (0x61...0x7A).contains(scalar) {
            index += 1
        }
        guard index > name, index < limit, content[index].value == 0x3B else {
            return nil
        }
        return index + 1
    }

    /// Whether the content scalars `range` show as they're written from display scalar `index` on (a reference in code,
    /// or one cmark doesn't know).
    private static func showsAsWritten(_ range: Range<Int>, from index: Int, in run: Run, display: [Scalar], content: [Scalar]) -> Bool {
        guard index + range.count <= run.display.upperBound else {
            return false
        }
        return range.indices.allSatisfy { display[index + $0 - range.lowerBound].value == content[$0].value }
    }

    /// Whether a content character can be the source of a displayed one: itself, or the line ending a soft break
    /// (shown as a space) or a hard break (U+2028) stands for, or the opening of an image (U+FFFC).
    private static func shows(_ shown: UInt32, _ source: UInt32) -> Bool {
        if shown == source {
            return true
        }
        switch shown {
        case 0x20, 0x2028:
            return source == 0x0A
        case 0xFFFC:
            return source == 0x21 || source == 0x3C
        default:
            return false
        }
    }

    private static func scalars(ofUTF8 bytes: [UInt8]) -> [Scalar] {
        var result: [Scalar] = []
        var offset = 0
        for scalar in String(utf8: bytes).unicodeScalars {
            result.append(Scalar(value: scalar.value, offset: offset))
            offset += UTF8.width(scalar)
        }
        return result
    }

    private static func scalars(ofUTF16 units: [UInt16]) -> [Scalar] {
        var result: [Scalar] = []
        var offset = 0
        for scalar in String(decoding: units, as: UTF16.self).unicodeScalars {
            result.append(Scalar(value: scalar.value, offset: offset))
            offset += UTF16.width(scalar)
        }
        return result
    }
}
