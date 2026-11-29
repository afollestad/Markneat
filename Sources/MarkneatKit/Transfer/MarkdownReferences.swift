import Foundation

/// Where a Markdown document names other files, rewritten in its source with every other byte kept: inline links' and
/// images' destinations (a footnote definition's too, raw here but read as a paragraph where footnotes are shown), link
/// reference definitions', and HTML tags' `src`, `href`, and each `srcset` URL.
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
        /// The edits made, undone, which give back the bytes as they were from `bytes` alone.
        public let reversal: Reversal
        /// The wiki links' targets it rewrote, as they were: what an undo puts back by name.
        public let wikiTargets: [String]
    }

    /// A rewrite's edits undone: each range of the rewritten bytes and what it held before, so undoing a move puts a
    /// note back byte for byte without keeping the whole of it.
    public struct Reversal: Sendable, Equatable {
        let pieces: [RewritePiece]

        public static let none = Reversal(pieces: [])

        public var isEmpty: Bool {
            pieces.isEmpty
        }

        /// `rewritten`, the very bytes the rewrite gave, as they were before it.
        public func undo(_ rewritten: [UInt8]) -> [UInt8] {
            var bytes = rewritten
            for piece in pieces.reversed() {
                bytes.replaceSubrange(piece.offset..<(piece.offset + piece.length), with: piece.original)
            }
            return bytes
        }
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
        let isWiki: Bool
    }

    /// How many edits are tried one at a time, re-parsing the document for each, when they don't all hold together,
    /// and how many bytes those re-parses may read in all, so a large document gives up sooner.
    static let maxSeparateChecks = 64
    static let separateCheckBudget = 32_000_000

    /// `bytes` with each destination `transform` maps (given as read, returning the new one percent-encoded as it
    /// should be written, or `nil` to keep it) rewritten in place, and each wiki link's target `wiki` maps (given and
    /// returned as written; `MarkdownReferences+Wiki.swift`). `parsed` is `bytes` already parsed, if at hand.
    ///
    /// Whatever stays as it was though `transform` maps it is reported in `skipped`: an edit the re-parse refused, and,
    /// by reading the result back, a destination the scan never found (written on the next line, or after an unclosed
    /// `<style>` mentioned in code).
    public static func rewrite(
        _ bytes: [UInt8],
        parsed: MarkdownDocument? = nil,
        _ transform: (String) -> String?,
        wiki: ((String) -> String?)? = nil
    ) -> Rewrite {
        rewrite(bytes, parsed: parsed, budget: separateCheckBudget, transform, wiki: wiki)
    }

    /// `rewrite(_:parsed:_:wiki:)` with `budget` bytes of separate re-parses.
    static func rewrite(
        _ bytes: [UInt8],
        parsed: MarkdownDocument?,
        budget: Int,
        _ transform: (String) -> String?,
        wiki: ((String) -> String?)? = nil
    ) -> Rewrite {
        let text = String(utf8: bytes)
        let edits = edits(in: text, transform, wiki: wiki)
        let original = parsed ?? MarkdownParser.parse(SourceBuffer(bytes: bytes))
        func holds(_ applied: [Edit]) -> Applied? {
            let rewritten = Array(apply(applied, to: text).utf8)
            let document = MarkdownParser.parse(SourceBuffer(bytes: rewritten))
            let reads = readsAsRewrite(of: original, document, transform: transform, wiki: wiki)
            return reads ? Applied(bytes: rewritten, document: document, edits: applied) : nil
        }
        var result = Applied(bytes: bytes, document: original, edits: [])
        var skipped: [String] = []
        var isSkipped: Set<String> = []
        func skip(_ destination: String) {
            if isSkipped.insert(destination).inserted {
                skipped.append(destination)
            }
        }
        // All of them together first; refused, path links' and tags' edits, then wiki links' on top, so a refused wiki
        // look-alike (a query's, in code) can only cost other wiki links.
        var checks = min(maxSeparateChecks, budget / max(bytes.count, 1))
        if let all = edits.isEmpty ? nil : holds(edits) {
            result = all
        } else if !edits.isEmpty {
            for batch in [edits.filter { !$0.isWiki }, edits.filter(\.isWiki)] where !batch.isEmpty {
                // When it's all of them, together they're refused already.
                let isAll = result.edits.count + batch.count == edits.count
                result = accepted(batch, onto: result, checks: &checks, isKnownToFail: isAll, holds: holds)
            }
        }
        // What's reported is what the result still reads unrewritten, not each edit turned away: one turned away in a
        // comment or code was only a look-alike, and reporting it would cry wolf.
        for destination in unrewritten(from: original, to: result.document, transform: transform) {
            skip(destination)
        }
        if let wiki {
            for target in unrewritten(from: original, to: result.document, transform: wiki, counts: wikiTargetCounts) {
                skip("[[" + target + "]]")
            }
        }
        let isChanged = result.bytes != bytes
        let reversal = isChanged ? reversal(of: result.edits, in: text) : .none
        let targets = result.edits.filter(\.isWiki).map(\.destination)
        return Rewrite(bytes: result.bytes, skipped: skipped, isChanged: isChanged, reversal: reversal, wikiTargets: targets)
    }

    /// `batch`'s edits on top of `base`'s: all, if they hold together; otherwise each that holds alone (some edit landed
    /// somewhere that only looks like a destination, inside code, say), as many as `checks` allows, then the rest
    /// together, since the one at fault is usually among the first.
    private static func accepted(
        _ batch: [Edit],
        onto base: Applied,
        checks: inout Int,
        isKnownToFail: Bool,
        holds: ([Edit]) -> Applied?
    ) -> Applied {
        if !isKnownToFail, let all = holds(base.edits + batch) {
            return all
        }
        var result = base
        var accepted = base.edits
        let separate = min(checks, batch.count)
        for edit in batch.prefix(separate) {
            if let rewritten = holds(accepted + [edit]) {
                accepted.append(edit)
                result = rewritten
            }
        }
        checks -= separate
        // With none tried apart, the rest is the batch, refused already.
        let rest = Array(batch.dropFirst(separate))
        if separate > 0, !rest.isEmpty, let rewritten = holds(accepted + rest) {
            result = rewritten
        }
        return result
    }

    /// An edit for each candidate in `text` that `transform`, or `wiki` for a wiki link, maps, in order and apart.
    private static func edits(in text: String, _ transform: (String) -> String?, wiki: ((String) -> String?)?) -> [Edit] {
        var edits: [Edit] = []
        for candidate in candidates(in: text, wiki: wiki != nil) {
            let mapped = candidate.syntax == .wiki ? wiki?(candidate.destination) : transform(candidate.destination)
            guard let new = mapped, new != candidate.destination, candidate.syntax != .wiki || isWikiTarget(new),
                  edits.last.map({ $0.range.upperBound <= candidate.range.lowerBound }) ?? true else {
                continue
            }
            let replacement = written(new, as: candidate.syntax)
            let isWiki = candidate.syntax == .wiki
            edits.append(Edit(range: candidate.range, replacement: replacement, destination: candidate.destination, isWiki: isWiki))
        }
        return edits
    }

    /// Edits applied, and what they gave.
    private struct Applied {
        let bytes: [UInt8]
        let document: MarkdownDocument
        let edits: [Edit]
    }

    /// `edits`, applied to `text`, undone: offsets move by what each edit before added or took away.
    private static func reversal(of edits: [Edit], in text: String) -> Reversal {
        var pieces: [RewritePiece] = []
        var shift = 0
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let start = text.utf8.distance(from: text.startIndex, to: edit.range.lowerBound)
            let original = Array(text[edit.range].utf8)
            let length = edit.replacement.utf8.count
            pieces.append(RewritePiece(offset: start + shift, length: length, original: original))
            shift += length - original.count
        }
        return Reversal(pieces: pieces)
    }

    /// The destinations `transform` maps that `rewritten` still reads more often than rewriting others into them
    /// accounts for: those some reference kept.
    private static func unrewritten(from original: MarkdownDocument, to rewritten: MarkdownDocument, transform: (String) -> String?) -> [String] {
        unrewritten(from: original, to: rewritten, transform: transform, counts: destinationCounts)
    }

    /// `unrewritten(from:to:transform:)`, of what `counts` counts.
    private static func unrewritten(
        from original: MarkdownDocument,
        to rewritten: MarkdownDocument,
        transform: (String) -> String?,
        counts: (MarkdownDocument) -> [String: Int]
    ) -> [String] {
        let before = counts(original)
        let after = counts(rewritten)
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
                    for destination in destinations(of: image) {
                        counts[destination, default: 0] += 1
                    }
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
                    for reference in tagDestinations(of: tag) {
                        counts[reference.destination, default: 0] += 1
                    }
                }
            case .text(let text) where leaf.kind == .raw(.footnoteDefinition) || leaf.kind == .raw(.referenceDefinition):
                // What isn't read as a paragraph is counted as written, so a rewrite refused there is reported. A
                // definitions leaf's footnotes after them are footnotes too; its definitions are the table's.
                guard let text = leaf.kind == .raw(.footnoteDefinition) ? text : footnotePart(of: text) else {
                    break
                }
                let reading = footnoteReading(text, references: document.references)
                reading.contents.forEach(collect)
                for candidate in reading.raw.flatMap({ candidates(in: String($0)) }) {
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

    /// Whether `target` can be written as a wiki link's target: nothing that would end it, or the link, early.
    static func isWikiTarget(_ target: String) -> Bool {
        !target.isEmpty && !target.contains { "[]|#".contains($0) || $0.isNewline }
    }

    /// Every destination-shaped run in `text`, in order and without overlaps; with `wiki`, wiki links' targets too.
    static func candidates(in text: String, wiki: Bool = false) -> [Candidate] {
        let paths = ordered(inlineDestinations(in: text) + definitionDestinations(in: text) + htmlDestinations(in: text))
        guard wiki else {
            return paths
        }
        // A path link's or tag's destination wins over a wiki link's target it overlaps; both are in order, so one pass.
        var links: [Candidate] = []
        var next = paths.startIndex
        for link in wikiCandidates(in: text) {
            while next < paths.endIndex, paths[next].range.upperBound <= link.range.lowerBound {
                next += 1
            }
            if next == paths.endIndex || !paths[next].range.overlaps(link.range) {
                links.append(link)
            }
        }
        return ordered(paths + links)
    }

    /// `found`, in order and without overlaps, the first of two that overlap kept.
    private static func ordered(_ found: [Candidate]) -> [Candidate] {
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
    /// value is escaped for its quotes, and an unquoted one that can't stay so is quoted.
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
        case .html(let quote):
            var value = HTMLEntities.escapeAttribute(destination)
            if quote == "'" {
                value = value.replacingOccurrences(of: "'", with: "&#39;")
            }
            if quote == nil, value.isEmpty || value.contains(where: { $0.isWhitespace || "\"'=<>`".contains($0) }) {
                return "\"" + value + "\""
            }
            return value
        case .wiki:
            return destination
        }
    }

    /// `scalar`'s UTF-8 bytes as `%XX` escapes.
    static func percentEncoded(_ scalar: Unicode.Scalar) -> String {
        String(scalar).utf8.map { String(format: "%%%02X", $0) }.joined()
    }

    /// The destinations of the files `document` shows, as read: Markdown images (whatever file they name, a video
    /// too), and the `src` and `srcset` URLs of `<img>`, `<video>`, `<audio>`, `<source>`, and `<embed>` tags.
    static func shownSources(in document: MarkdownDocument) -> Set<String> {
        var sources: Set<String> = []
        func collect(html: String) {
            for (_, tag) in HTMLTokenizer.tags(html) {
                for reference in tagDestinations(of: tag) where reference.attribute != "href" {
                    sources.insert(reference.destination)
                }
            }
        }
        func collect(_ content: InlineContent) {
            let text = Array(content.text.utf16)
            for span in content.spans {
                switch span.style {
                case .image(let image):
                    sources.formUnion(destinations(of: image))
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
            case .text(let text) where leaf.kind == .raw(.footnoteDefinition):
                // A footnote shows its images where footnotes are shown; one read as written, the images its scan finds,
                // as a look-alike only costs a copy.
                let reading = footnoteReading(text, references: document.references)
                reading.contents.forEach(collect)
                for body in reading.raw {
                    collect(html: String(body))
                    sources.formUnion(imageDestinations(in: String(body)))
                }
            default:
                break
            }
        }
        return sources
    }

    /// What an image names: its source, and, written as an `<img>` tag, each URL in its `srcset` too.
    static func destinations(of image: ImageSpec) -> [String] {
        guard let html = image.htmlTag, let tag = HTMLTag(html) else {
            return [image.source]
        }
        let found = tagDestinations(of: tag).map(\.destination)
        return found.isEmpty ? [image.source] : found
    }

    /// The attributes that name a file in `tag`: what it shows (`src`, and an image's or picture source's `srcset`) or
    /// leads to (`href`).
    static func linkAttributes(of tag: HTMLTag) -> [String] {
        switch tag.name {
        case "img", "source": ["src", "srcset"]
        case "video", "audio", "embed": ["src"]
        case "a": ["href"]
        default: []
        }
    }

    /// Each file `tag` names, as read, by the attribute naming it: the first of each link attribute, as a browser reads
    /// it, and each URL in a `srcset`.
    static func tagDestinations(of tag: HTMLTag) -> [(attribute: String, destination: String)] {
        guard !tag.isClosing else {
            return []
        }
        var found: [(attribute: String, destination: String)] = []
        for attribute in linkAttributes(of: tag) {
            guard let value = tag.value(of: attribute), !value.isEmpty else {
                continue
            }
            if attribute == "srcset" {
                found += srcsetURLs(in: value, value.startIndex..<value.endIndex).map { (attribute, String(value[$0])) }
            } else {
                found.append((attribute, value))
            }
        }
        return found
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

/// One edit of a rewrite, undone (`MarkdownReferences.Reversal`): where its replacement starts in the rewritten bytes,
/// how long it is, and what it replaced.
struct RewritePiece: Sendable, Equatable {
    let offset: Int
    let length: Int
    let original: [UInt8]
}

/// How a destination is written, which a rewrite of it keeps (`MarkdownReferences`).
enum MarkdownReferenceSyntax: Equatable {
    /// A Markdown destination, written between `<` and `>` or bare; its range covers it, brackets included.
    case markdown(angled: Bool)
    /// An HTML attribute's value, or one URL in a `srcset`, inside the quotes `quote` (`nil` for an unquoted value);
    /// its range covers just that.
    case html(quote: Character?)
    /// A wiki link's target, written as is (`MarkdownReferences+Wiki.swift`).
    case wiki
}
