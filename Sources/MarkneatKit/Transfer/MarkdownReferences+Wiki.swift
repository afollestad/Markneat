import Foundation

/// Obsidian's wiki links (`[[Note]]`, `[[Folder/Note#Heading|Shown]]`) and embeds (`![[photo.png|300]]`), which
/// Markneat reads as text: where they're written, and where they read in a block's text, so a rewrite of one's target
/// keeps everything else as it was. What a target names is for the caller to work out (`LinkFollower`), as Obsidian
/// finds a file by the end of its path, anywhere in the vault.
extension MarkdownReferences {
    /// One wiki link: its target (the path before any `#` or `|`) and the whole of it, `[[` to `]]`.
    struct WikiLink {
        let target: Range<String.Index>
        let whole: Range<String.Index>
    }

    /// Each wiki link in `text`, in order: a `[[` (unescaped, with `escapes`, as in source) up to the `]]` closing it,
    /// with no bracket or line break in between, found by reading on only to the first of those, so a long line of
    /// brackets reads once. A table cell's `\|`, its alias's separator there, ends a target as `|` does.
    static func wikiLinks(in text: String, escapes: Bool = true) -> [WikiLink] {
        var found: [WikiLink] = []
        var searchStart = text.startIndex
        while let open = text.range(of: "[[", range: searchStart..<text.endIndex) {
            searchStart = open.upperBound
            // Escaped by an odd run of backslashes before it (an even one escapes itself); `\[[[Note]]` may link at the
            // next bracket.
            let backslashes = escapes ? text[..<open.lowerBound].reversed().prefix { $0 == "\\" }.count : 0
            if !backslashes.isMultiple(of: 2) {
                searchStart = text.index(after: open.lowerBound)
                continue
            }
            guard let stop = text[open.upperBound...].firstIndex(where: { $0 == "[" || $0 == "]" || $0.isNewline }),
                  text[stop...].hasPrefix("]]") else {
                // `[[[Note]]`: the link may open at the next bracket.
                searchStart = text.index(after: open.lowerBound)
                continue
            }
            let close = stop..<text.index(stop, offsetBy: 2)
            let inner = text[open.upperBound..<close.lowerBound]
            var end = inner.firstIndex { $0 == "|" || $0 == "#" } ?? inner.endIndex
            if end < inner.endIndex, text[end] == "|", end > inner.startIndex, text[text.index(before: end)] == "\\" {
                end = text.index(before: end)
            }
            searchStart = close.upperBound
            // A tag inside (`[[<img src="a.png">]]`) is HTML to rewrite, not a target.
            guard !inner[inner.startIndex..<end].allSatisfy(\.isWhitespace), !inner[inner.startIndex..<end].contains("<") else {
                continue
            }
            found.append(WikiLink(target: inner.startIndex..<end, whole: open.lowerBound..<close.upperBound))
        }
        return found
    }

    /// The wiki links in `text`, as a rewrite's candidates.
    static func wikiCandidates(in text: String) -> [Candidate] {
        wikiLinks(in: text).map { Candidate(range: $0.target, destination: String(text[$0.target]), syntax: .wiki) }
    }

    /// The wiki links `content` reads, each target's place in its text (UTF-16 offsets) and the target: those whose
    /// opening and target are outside a code span, an image, a footnote marker, or a tag shown as written, which a
    /// rewrite mustn't touch.
    /// One in its alias or heading (`[[String#split|`split()`]]`) leaves the link one.
    static func wikiTargets(in content: InlineContent) -> [(range: Range<Int>, target: String)] {
        let text = content.text
        let kept = content.spans.compactMap { span -> Range<Int>? in
            switch span.style {
            case .code, .image, .footnoteReference, .raw: span.range
            default: nil
            }
        }
        // A block's text, its escapes read: a backslash before a link is one shown.
        return wikiLinks(in: text, escapes: false).compactMap { link in
            let opening = text.utf16.distance(from: text.startIndex, to: link.whole.lowerBound)
                ..< text.utf16.distance(from: text.startIndex, to: link.target.upperBound)
            guard !kept.contains(where: { $0.overlaps(opening) }) else {
                return nil
            }
            let target = text.utf16.distance(from: text.startIndex, to: link.target.lowerBound)
                ..< text.utf16.distance(from: text.startIndex, to: link.target.upperBound)
            return (target, String(text[link.target]))
        }
    }

    /// How often `document` reads each wiki link's target: in every block's text a rewrite can reach, front matter's
    /// properties (`up: "[[Projects]]"`), and a footnote read as written, whose links count as written there, so a
    /// rewrite refused there is reported.
    static func wikiTargetCounts(in document: MarkdownDocument) -> [String: Int] {
        var counts: [String: Int] = [:]
        func collect(_ content: InlineContent) {
            for link in wikiTargets(in: content) {
                counts[link.target, default: 0] += 1
            }
        }
        func collect(written text: String) {
            for link in wikiLinks(in: text) {
                counts[String(text[link.target]), default: 0] += 1
            }
        }
        for leaf in document.leaves {
            switch LeafContentReader.content(of: leaf, in: document) {
            case .inline(let content):
                collect(content)
            case .cells(let cells):
                cells.forEach(collect)
            case .text(let text) where leaf.kind == .raw(.footnoteDefinition) || leaf.kind == .raw(.referenceDefinition):
                guard let text = leaf.kind == .raw(.footnoteDefinition) ? text : footnotePart(of: text) else {
                    break
                }
                let reading = footnoteReading(text, references: document.references)
                reading.contents.forEach(collect)
                reading.raw.forEach { collect(written: String($0)) }
            case .text(let text) where leaf.kind == .frontMatter:
                collect(written: text)
            default:
                break
            }
        }
        return counts
    }
}
