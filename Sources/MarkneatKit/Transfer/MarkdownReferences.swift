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
        rewrite(bytes, parsed: parsed, budget: separateCheckBudget, transform)
    }

    /// `rewrite(_:parsed:_:)` with `budget` bytes of separate re-parses.
    static func rewrite(_ bytes: [UInt8], parsed: MarkdownDocument?, budget: Int, _ transform: (String) -> String?) -> Rewrite {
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
        var isSkipped: Set<String> = []
        func skip(_ destination: String) {
            if isSkipped.insert(destination).inserted {
                skipped.append(destination)
            }
        }
        if let all = edits.isEmpty ? nil : holds(edits) {
            result = all
        } else if !edits.isEmpty {
            // Some edit landed somewhere that only looks like a destination (inside code, say): keep each that holds alone,
            // as many as the budget allows, then try the rest together, since the one at fault is usually among the first.
            var accepted: [Edit] = []
            let checks = min(maxSeparateChecks, budget / max(bytes.count, 1))
            for edit in edits.prefix(checks) {
                if let rewritten = holds(accepted + [edit]) {
                    accepted.append(edit)
                    result = rewritten
                }
            }
            let rest = Array(edits.dropFirst(checks))
            if !rest.isEmpty, let rewritten = holds(accepted + rest) {
                result = rewritten
            }
        }
        // What's reported is what the result still reads unrewritten, not each edit turned away: one turned away in a
        // comment or code was only a look-alike, and reporting it would cry wolf.
        for destination in unrewritten(from: original, to: result.document, transform: transform) {
            skip(destination)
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

    /// How often `document` reads each destination: its links, images, and reference definitions, the file references
    /// of its HTML blocks' tags and of tags shown as written inline, and the links in footnotes, kept as raw text here
    /// but links where they're shown.
    static func destinationCounts(in document: MarkdownDocument) -> [String: Int] {
        var counts: [String: Int] = [:]
        func collect(_ content: InlineContent) {
            let text = Array(content.text.utf16)
            for span in content.spans {
                switch span.style {
                case .link(let link):
                    counts[link.destination, default: 0] += 1
                case .image(let image):
                    counts[image.source, default: 0] += 1
                case .raw where span.range.upperBound <= text.count:
                    // An inline tag shown as written (`<video src>`, `<audio src>`) still names its file.
                    for candidate in htmlDestinations(in: String(decoding: text[span.range], as: UTF16.self)) {
                        counts[candidate.destination, default: 0] += 1
                    }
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
            case .text(let text) where leaf.kind == .raw(.footnoteDefinition):
                for candidate in candidates(in: text) {
                    counts[candidate.destination, default: 0] += 1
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

    /// The destinations of the files `document` shows, as read: Markdown images (whatever file they name, a video
    /// too), and the `src` of HTML blocks' `<img>`, `<video>`, `<audio>`, `<source>`, and `<embed>` tags.
    static func shownSources(in document: MarkdownDocument) -> Set<String> {
        var sources: Set<String> = []
        func collect(html: String) {
            for (_, tag) in HTMLTokenizer.tags(html) where !tag.isClosing && linkAttribute(of: tag) == "src" {
                if let source = tag.value(of: "src"), !source.isEmpty {
                    sources.insert(source)
                }
            }
        }
        func collect(_ content: InlineContent) {
            let text = Array(content.text.utf16)
            for span in content.spans {
                switch span.style {
                case .image(let image):
                    sources.insert(image.source)
                case .raw where span.range.upperBound <= text.count:
                    // An inline tag shown as written (`Listen: <audio src>`) shows its file as one in a block does.
                    collect(html: String(decoding: text[span.range], as: UTF16.self))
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
                collect(html: text)
            default:
                break
            }
        }
        return sources
    }

    /// The attribute naming a file in a tag of this kind: a link's `href`, and the `src` of whatever shows a file
    /// (an image, a video or its poster frame's alternatives, audio, an embed).
    static func linkAttribute(of tag: HTMLTag) -> String? {
        switch tag.name {
        case "img", "video", "audio", "source", "embed": "src"
        case "a": "href"
        default: nil
        }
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

/// How a destination is written, which a rewrite of it keeps (`MarkdownReferences`).
enum MarkdownReferenceSyntax {
    /// A Markdown destination, written between `<` and `>` or bare; its range covers it, brackets included.
    case markdown(angled: Bool)
    /// An HTML tag's attribute; its range covers the whole tag.
    case html(HTMLTag, attribute: String)
}
