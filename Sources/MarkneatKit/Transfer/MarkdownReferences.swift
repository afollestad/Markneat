import Foundation

/// Where a Markdown document names other files, rewritten in its source with every other byte kept: inline links' and
/// images' destinations, link reference definitions', and HTML `<img src>` and `<a href>` values.
///
/// The scan reads syntax, not structure, so it also finds look-alikes inside code spans, code blocks, and raw text.
/// `rewrite(_:_:)` keeps only edits a re-parse confirms (`readsAsRewrite(of:_:transform:)`): the document must read
/// exactly as before, apart from destinations that became what `transform` makes of them.
public enum MarkdownReferences {
    public struct Rewrite: Sendable, Equatable {
        public let bytes: [UInt8]
        /// Destinations `transform` changed but that couldn't be rewritten so the document still reads the same, each
        /// once, in order.
        public let skipped: [String]
        public let isChanged: Bool
    }

    /// One destination as written.
    struct Candidate {
        let range: Range<String.Index>
        /// What a reader takes it for: escapes and character references decoded.
        let destination: String
        let syntax: MarkdownReferenceSyntax
    }

    /// One candidate's replacement.
    private struct Edit {
        let range: Range<String.Index>
        let replacement: String
        let destination: String
    }

    /// How many edits are tried one at a time, re-parsing the document for each, when they don't all hold together,
    /// and how many bytes those re-parses may read in all, so a large document gives up sooner.
    static let maxSeparateChecks = 64
    static let separateCheckBudget = 32_000_000

    /// `bytes` with each destination `transform` maps (given as read, returning the new one percent-encoded as it
    /// should be written, or `nil` to keep it) rewritten in place. `parsed` is `bytes` already parsed, if at hand.
    ///
    /// Whatever stays as it was though `transform` maps it is reported in `skipped`: an edit the re-parse refused, and,
    /// by reading the result back, a destination the scan never found (written on the next line, or after an unclosed
    /// `<style>` mentioned in code).
    public static func rewrite(_ bytes: [UInt8], parsed: MarkdownDocument? = nil, _ transform: (String) -> String?) -> Rewrite {
        let text = String(utf8: bytes)
        var edits: [Edit] = []
        for candidate in candidates(in: text) {
            guard let new = transform(candidate.destination), new != candidate.destination,
                  edits.last.map({ $0.range.upperBound <= candidate.range.lowerBound }) ?? true else {
                continue
            }
            edits.append(Edit(range: candidate.range, replacement: written(new, as: candidate.syntax), destination: candidate.destination))
        }
        let original = parsed ?? MarkdownParser.parse(SourceBuffer(bytes: bytes))
        func holds(_ applied: [Edit]) -> (bytes: [UInt8], document: MarkdownDocument)? {
            let rewritten = Array(apply(applied, to: text).utf8)
            let document = MarkdownParser.parse(SourceBuffer(bytes: rewritten))
            return readsAsRewrite(of: original, document, transform: transform) ? (rewritten, document) : nil
        }
        var result = (bytes: bytes, document: original)
        var skipped: [String] = []
        if let all = edits.isEmpty ? nil : holds(edits) {
            result = all
        } else {
            // Some edit landed somewhere that only looks like a destination (inside code, say): keep each that holds alone.
            var accepted: [Edit] = []
            let checks = min(maxSeparateChecks, separateCheckBudget / max(bytes.count, 1))
            for (index, edit) in edits.enumerated() {
                if index < checks, let rewritten = holds(accepted + [edit]) {
                    accepted.append(edit)
                    result = rewritten
                } else if !skipped.contains(edit.destination) {
                    skipped.append(edit.destination)
                }
            }
        }
        for destination in unrewritten(from: original, to: result.document, transform: transform) where !skipped.contains(destination) {
            skipped.append(destination)
        }
        return Rewrite(bytes: result.bytes, skipped: skipped, isChanged: result.bytes != bytes)
    }

    /// The destinations `transform` maps that `rewritten` still reads more often than rewriting others into them
    /// accounts for: those some reference kept.
    private static func unrewritten(from original: MarkdownDocument, to rewritten: MarkdownDocument, transform: (String) -> String?) -> [String] {
        let before = destinationCounts(in: original)
        let after = destinationCounts(in: rewritten)
        var targets: [String: String] = [:]
        var produced: [String: Int] = [:]
        for (destination, count) in before {
            if let new = transform(destination), new != destination {
                targets[destination] = new
                produced[new, default: 0] += count
            }
        }
        return targets.keys.sorted().filter { after[$0, default: 0] > produced[$0, default: 0] }
    }

    /// How often `document` reads each destination: its links, images, and reference definitions, and the `<img src>`
    /// and `<a href>` of its HTML blocks.
    static func destinationCounts(in document: MarkdownDocument) -> [String: Int] {
        var counts: [String: Int] = [:]
        func collect(_ content: InlineContent) {
            for span in content.spans {
                switch span.style {
                case .link(let link):
                    counts[link.destination, default: 0] += 1
                case .image(let image):
                    counts[image.source, default: 0] += 1
                default:
                    break
                }
            }
        }
        for leaf in document.leaves {
            switch LeafContentReader.content(of: leaf, in: document) {
            case .inline(let content):
                collect(content)
            case .cells(let cells):
                cells.forEach(collect)
            case .text(let text) where leaf.kind == .htmlBlock:
                for (_, tag) in HTMLTokenizer.tags(text) {
                    if let attribute = linkAttribute(of: tag), let value = tag.value(of: attribute) {
                        counts[value, default: 0] += 1
                    }
                }
            default:
                break
            }
        }
        for definition in document.references.definitions.values {
            counts[definition.destination, default: 0] += 1
        }
        return counts
    }

    /// Every destination-shaped run in `text`, in order and without overlaps.
    static func candidates(in text: String) -> [Candidate] {
        let found = inlineDestinations(in: text) + definitionDestinations(in: text) + htmlDestinations(in: text)
        var ordered: [Candidate] = []
        for candidate in found.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            if let last = ordered.last, candidate.range.lowerBound < last.range.upperBound {
                continue
            }
            ordered.append(candidate)
        }
        return ordered
    }

    /// `destination` as `syntax` writes it. A bare one can't hold whitespace or control characters, which are
    /// percent-encoded as UTF-8, and escapes `(`, `)`, `<`, `>`, and `\\` with a backslash, which reads back as the
    /// character itself, so a fragment such as `#a-(b)` stays what it was; an angled one escapes its brackets. An HTML
    /// attribute's value is replaced where it's written, so the rest of the tag keeps its spacing and line breaks.
    static func written(_ destination: String, as syntax: MarkdownReferenceSyntax) -> String {
        switch syntax {
        case .markdown(angled: true):
            var escaped = ""
            for character in destination {
                if character == "<" || character == ">" || character == "\\" {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
            return "<" + escaped + ">"
        case .markdown(angled: false):
            var encoded = ""
            for scalar in destination.unicodeScalars {
                if scalar.properties.isWhitespace || scalar.value < 0x20 || scalar.value == 0x7F {
                    encoded += percentEncoded(scalar)
                } else {
                    if "<>()\\".unicodeScalars.contains(scalar) {
                        encoded += "\\"
                    }
                    encoded.unicodeScalars.append(scalar)
                }
            }
            return encoded
        case .html(var tag, let attribute):
            let value = HTMLEntities.escapeAttribute(destination)
            if let spliced = splicing(value, into: attribute, of: tag.source) {
                return spliced
            }
            tag.setAttribute(attribute, to: value)
            return tag.source
        }
    }

    /// `scalar`'s UTF-8 bytes as `%XX` escapes.
    static func percentEncoded(_ scalar: Unicode.Scalar) -> String {
        String(scalar).utf8.map { String(format: "%%%02X", $0) }.joined()
    }

    /// `tag`, as written, with `attribute`'s value replaced by `value` and every other byte kept; `nil` when the
    /// attribute isn't found with a value.
    private static func splicing(_ value: String, into attribute: String, of tag: String) -> String? {
        var index = tag.index(after: tag.startIndex)
        func skip(while predicate: (Character) -> Bool) {
            while index < tag.endIndex, predicate(tag[index]) {
                index = tag.index(after: index)
            }
        }
        // The tag's name, then its attributes in turn.
        skip { !$0.isWhitespace && $0 != ">" && $0 != "/" }
        while index < tag.endIndex {
            skip { $0.isWhitespace || $0 == "/" }
            let nameStart = index
            skip { !$0.isWhitespace && $0 != "=" && $0 != ">" && $0 != "/" }
            guard index > nameStart else {
                return nil
            }
            let name = tag[nameStart..<index]
            skip { $0.isWhitespace }
            guard index < tag.endIndex, tag[index] == "=" else {
                continue
            }
            index = tag.index(after: index)
            skip { $0.isWhitespace }
            guard index < tag.endIndex else {
                return nil
            }
            let valueRange: Range<String.Index>
            if tag[index] == "\"" || tag[index] == "'" {
                let quote = tag[index]
                let start = tag.index(after: index)
                guard let end = tag[start...].firstIndex(of: quote) else {
                    return nil
                }
                valueRange = start..<end
                index = tag.index(after: end)
            } else {
                let start = index
                skip { !$0.isWhitespace && $0 != ">" }
                valueRange = start..<index
            }
            if name.caseInsensitiveCompare(attribute) == .orderedSame {
                return tag.replacingCharacters(in: valueRange, with: value)
            }
        }
        return nil
    }

    // MARK: - Scanning

    /// Each `](` followed by a destination: an inline link's or image's.
    private static func inlineDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var searchStart = text.startIndex
        while let marker = text.range(of: "](", range: searchStart..<text.endIndex) {
            searchStart = marker.upperBound
            if let candidate = destination(in: text, from: marker.upperBound) {
                found.append(candidate)
            }
        }
        return found
    }

    /// Each line opening, past any quote markers, list markers, and indentation, with `[label]:` and a destination.
    private static func definitionDestinations(in text: String) -> [Candidate] {
        var found: [Candidate] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex { $0.isNewline } ?? text.endIndex
            if let candidate = definition(in: text, line: lineStart..<lineEnd) {
                found.append(candidate)
            }
            lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        return found
    }

    private static func definition(in text: String, line: Range<String.Index>) -> Candidate? {
        // A footnote's `[^label]:` is text, whose own links the inline scan finds.
        guard let open = labelStart(in: text, line: line), text.index(after: open) < line.upperBound, text[text.index(after: open)] != "^" else {
            return nil
        }
        // The label: up to the first unescaped `]`, which must be followed by `:`.
        var position = text.index(after: open)
        while position < line.upperBound {
            let character = text[position]
            if character == "]" {
                break
            }
            if character == "[" {
                return nil
            }
            position = text.index(after: position)
            if character == "\\", position < line.upperBound {
                position = text.index(after: position)
            }
        }
        guard position < line.upperBound, text.index(after: open) != position else {
            return nil
        }
        let colon = text.index(after: position)
        guard colon < line.upperBound, text[colon] == ":" else {
            return nil
        }
        return destination(in: text, from: text.index(after: colon), within: line.upperBound)
    }

    /// The `[` opening a line, past its indentation and any container markers: `>`, `-`/`+`/`*`, and `1.`/`1)`.
    private static func labelStart(in text: String, line: Range<String.Index>) -> String.Index? {
        var index = line.lowerBound
        while index < line.upperBound {
            let character = text[index]
            let next = text.index(after: index)
            if character == " " || character == "\t" || character == ">" {
                index = next
            } else if "-+*".contains(character), next < line.upperBound, text[next] == " " {
                index = next
            } else if character.isASCII, character.isNumber {
                let digitsEnd = text[index..<line.upperBound].firstIndex { !($0.isASCII && $0.isNumber) } ?? line.upperBound
                guard digitsEnd < line.upperBound, text[digitsEnd] == "." || text[digitsEnd] == ")" else {
                    return nil
                }
                index = text.index(after: digitsEnd)
            } else {
                return character == "[" ? index : nil
            }
        }
        return nil
    }

    /// The destination starting at `start`, after spaces and tabs: `<…>` or a run of non-space characters with
    /// balanced parentheses, on this line.
    private static func destination(in text: String, from start: String.Index, within limit: String.Index? = nil) -> Candidate? {
        let end = limit ?? text.endIndex
        guard let first = text[start..<end].firstIndex(where: { $0 != " " && $0 != "\t" }) else {
            return nil
        }
        return text[first] == "<" ? angledDestination(in: text, from: first, within: end) : bareDestination(in: text, from: first, within: end)
    }

    /// `<…>`, with no line break or unescaped `<` inside.
    private static func angledDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        var index = text.index(after: first)
        while index < end {
            let character = text[index]
            if character == ">" {
                let raw = text[text.index(after: first)..<index]
                return Candidate(range: first..<text.index(after: index), destination: decoded(raw), syntax: .markdown(angled: true))
            }
            if character == "<" || character.isNewline {
                return nil
            }
            index = text.index(after: index)
            if character == "\\", index < end {
                index = text.index(after: index)
            }
        }
        return nil
    }

    /// A run up to an ASCII space or control character, as cmark reads one (other whitespace belongs to it), or a `)`
    /// that closes no `(` in it.
    private static func bareDestination(in text: String, from first: String.Index, within end: String.Index) -> Candidate? {
        var index = first
        var depth = 0
        while index < end {
            let character = text[index]
            if character.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) {
                break
            }
            let next = text.index(after: index)
            if character == "\\", next < end, text[next].isASCIIPunctuation {
                index = text.index(after: next)
                continue
            }
            if character == ")" {
                if depth == 0 {
                    break
                }
                depth -= 1
            } else if character == "(" {
                depth += 1
            }
            index = next
        }
        guard index > first, depth == 0 else {
            return nil
        }
        return Candidate(range: first..<index, destination: decoded(text[first..<index]), syntax: .markdown(angled: false))
    }

    /// Each `<img src>` and `<a href>` with a value.
    private static func htmlDestinations(in text: String) -> [Candidate] {
        HTMLTokenizer.tags(text).compactMap { range, tag in
            guard !tag.isClosing, let attribute = linkAttribute(of: tag), let value = tag.value(of: attribute), !value.isEmpty else {
                return nil
            }
            return Candidate(range: range, destination: value, syntax: .html(tag, attribute: attribute))
        }
    }

    /// The destinations `document`'s images show, as read: Markdown images, and `<img>` tags inline and in HTML blocks.
    static func imageSources(in document: MarkdownDocument) -> Set<String> {
        var sources: Set<String> = []
        func collect(_ content: InlineContent) {
            for span in content.spans {
                if case .image(let image) = span.style {
                    sources.insert(image.source)
                }
            }
        }
        for leaf in document.leaves {
            switch LeafContentReader.content(of: leaf, in: document) {
            case .inline(let content):
                collect(content)
            case .cells(let cells):
                cells.forEach(collect)
            case .text(let text) where leaf.kind == .htmlBlock:
                for (_, tag) in HTMLTokenizer.imageTags(text) {
                    if let source = tag.value(of: "src") {
                        sources.insert(source)
                    }
                }
            default:
                break
            }
        }
        return sources
    }

    /// The attribute naming a file in a tag of this kind.
    static func linkAttribute(of tag: HTMLTag) -> String? {
        switch tag.name {
        case "img": "src"
        case "a": "href"
        default: nil
        }
    }

    /// A Markdown destination as read: backslash escapes and character references decoded.
    private static func decoded(_ raw: Substring) -> String {
        var unescaped = ""
        var index = raw.startIndex
        while index < raw.endIndex {
            let character = raw[index]
            let next = raw.index(after: index)
            if character == "\\", next < raw.endIndex, raw[next].isASCIIPunctuation {
                unescaped.append(raw[next])
                index = raw.index(after: next)
            } else {
                unescaped.append(character)
                index = next
            }
        }
        return HTMLEntities.decode(Substring(unescaped))
    }

    /// `text` with `edits`, in order and apart, applied.
    private static func apply(_ edits: [Edit], to text: String) -> String {
        var result = ""
        var written = text.startIndex
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            result += text[written..<edit.range.lowerBound]
            result += edit.replacement
            written = edit.range.upperBound
        }
        return result + text[written...]
    }
}

private extension Character {
    var isASCIIPunctuation: Bool {
        isASCII && (isPunctuation || isSymbol)
    }
}

/// How a destination is written, which a rewrite of it keeps (`MarkdownReferences`).
enum MarkdownReferenceSyntax {
    /// A Markdown destination, written between `<` and `>` or bare; its range covers it, brackets included.
    case markdown(angled: Bool)
    /// An HTML tag's attribute; its range covers the whole tag.
    case html(HTMLTag, attribute: String)
}
