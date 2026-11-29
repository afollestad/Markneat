import Foundation

extension MarkdownReferences {
    /// Whether `new` reads exactly as `old`, block for block, apart from link and image destinations, each of which is
    /// either as it was or what `transform` makes of it, and wiki links' targets, as they were or what `wiki` makes of
    /// them. Anything else an edit changed (text in a code span or block, a block's kind, a title) fails it.
    static func readsAsRewrite(
        of old: MarkdownDocument,
        _ new: MarkdownDocument,
        transform: (String) -> String?,
        wiki: ((String) -> String?)? = nil
    ) -> Bool {
        withoutActuallyEscaping(transform) { transform in
            let check = RewriteCheck(transform: transform, wiki: wiki, oldReferences: old.references, newReferences: new.references)
            return readsAsRewrite(of: old, new, check: check)
        }
    }

    private static func readsAsRewrite(of old: MarkdownDocument, _ new: MarkdownDocument, check: RewriteCheck) -> Bool {
        guard old.leaves.count == new.leaves.count, check.definitionsMatch(old.references, new.references) else {
            return false
        }
        for (oldLeaf, newLeaf) in zip(old.leaves, new.leaves) {
            guard sameKind(oldLeaf.kind, newLeaf.kind) else {
                return false
            }
            let before = LeafContentReader.content(of: oldLeaf, in: old)
            let after = LeafContentReader.content(of: newLeaf, in: new)
            guard check.contentMatches(before, after, kind: oldLeaf.kind) else {
                return false
            }
        }
        return true
    }
}

extension MarkdownReferences {
    /// Whether two leaves are the same kind, a table row by its role and its table's alignments: a table's identifier
    /// comes from the parse chunk it fell in, which a rewrite that shifts a large document's bytes can change.
    static func sameKind(_ old: LeafKind, _ new: LeafKind) -> Bool {
        if case .tableRow(let before) = old, case .tableRow(let after) = new {
            return before.role == after.role && before.table.alignments == after.table.alignments
        }
        return old == new
    }

    /// A footnote definition leaf's definitions (consecutive ones, with no blank line between, share a leaf), each as
    /// its `[^label]:` as written, with up to three spaces before it, and what it says after; `nil` if `text` doesn't
    /// open with one.
    static func footnotes(in text: String) -> [(label: Substring, body: Substring)]? {
        var found: [(label: Substring, body: Substring)] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            // Lines as the parse joined them, a line feed apart: a line separator (U+2028) or form feed stays in its line.
            let lineEnd = text[lineStart...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
            if let labelEnd = footnoteLabelEnd(in: text, line: lineStart..<lineEnd) {
                if let last = found.popLast() {
                    found.append((last.label, text[last.body.startIndex..<lineStart]))
                }
                found.append((text[lineStart..<labelEnd], text[labelEnd...]))
            } else if found.isEmpty {
                return nil
            }
            lineStart = lineEnd
        }
        return found.isEmpty ? nil : found
    }

    /// A link reference definitions leaf's footnotes, and its definitions, each line with the definition or footnote it
    /// opens or continues (cmark, footnotes off, reads a footnote among definitions, with no blank line between, as
    /// another definition); `footnotes` is `nil` if there are none. A label counts past any indentation; a footnote's
    /// later lines keep theirs, as it reads them. A footnote whose label holds a space (`[^my note]:`) is no definition to
    /// cmark, so it ends the leaf rather than joining it, and a rewrite of a link in it there is refused and reported.
    static func definitionParts(of text: String) -> (definitions: String, footnotes: String?) {
        var definitions = ""
        var footnotes = ""
        var inFootnote = false
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
            let opening = text[lineStart..<lineEnd].firstIndex { $0 != " " && $0 != "\t" } ?? lineStart
            let opensFootnote = footnoteLabelEnd(in: text, line: opening..<lineEnd) != nil
            if opensFootnote {
                inFootnote = true
            } else if definition(in: text, line: opening..<lineEnd) != nil {
                inFootnote = false
            }
            if inFootnote {
                footnotes += text[(opensFootnote ? opening : lineStart)..<lineEnd]
            } else {
                definitions += text[lineStart..<lineEnd]
            }
            lineStart = lineEnd
        }
        return (definitions, footnotes.isEmpty ? nil : footnotes)
    }

    /// The footnotes a link reference definitions leaf holds among its definitions (`definitionParts`); `nil` if none.
    static func footnotePart(of text: String) -> String? {
        definitionParts(of: text).footnotes
    }

    /// Where `[^label]:` opening `line`, past up to three spaces, ends; the label runs to the first unescaped `]`.
    private static func footnoteLabelEnd(in text: String, line: Range<String.Index>) -> String.Index? {
        var index = line.lowerBound
        var spaces = 0
        while index < line.upperBound, text[index] == " ", spaces < 3 {
            index = text.index(after: index)
            spaces += 1
        }
        guard text[index..<line.upperBound].hasPrefix("[^") else {
            return nil
        }
        index = text.index(index, offsetBy: 2)
        while index < line.upperBound, text[index] != "]" {
            index = text.index(after: index)
            if text[text.index(before: index)] == "\\", index < line.upperBound {
                index = text.index(after: index)
            }
        }
        guard index < line.upperBound, text.index(after: index) < line.upperBound, text[text.index(after: index)] == ":" else {
            return nil
        }
        return text.index(index, offsetBy: 2)
    }

    /// A footnote definition leaf's definitions as read where footnotes are shown: those read as a paragraph's text, and
    /// the rest as written, the whole leaf when it doesn't read as definitions.
    static func footnoteReading(_ text: String, references: ReferenceTable) -> (contents: [InlineContent], raw: [Substring]) {
        guard let notes = footnotes(in: text) else {
            return ([], [text[...]])
        }
        var contents: [InlineContent] = []
        var raw: [Substring] = []
        for note in notes {
            if let content = footnoteContent(note.body, references: references) {
                contents.append(content)
            } else {
                raw.append(note.body)
            }
        }
        return (contents, raw)
    }

    /// What a footnote's `body` says where footnotes are shown: a paragraph's text. `nil` for one with a line that may
    /// open another block there, whose links may read otherwise (as written, or apart from a code span the paragraph
    /// reading would run into them); it's compared, and counted, as written. That's HTML or a code fence on any line;
    /// indented code, past the footnote's own four columns, on its first line with text; and a line that may open, or
    /// underline, another block (`mayOpenBlock`) on its first, or on a later one indented as its content is.
    static func footnoteContent(_ body: Substring, references: ReferenceTable) -> InlineContent? {
        var isFirst = true
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let opening = line.drop { $0 == " " || $0 == "\t" }
            guard !opening.isEmpty else {
                continue
            }
            // A later line indented less than the footnote's content continues its paragraph, whatever it opens with.
            if opening.hasPrefix("<") || opening.hasPrefix("```") || opening.hasPrefix("~~~") || isFirst && indent >= 8
                || (isFirst || indent >= 4) && mayOpenBlock(opening) {
                return nil
            }
            isFirst = false
        }
        return InlineParser.parse(Array(body.utf8), references: references)
    }

    /// Whether `line`, its indentation dropped, may open a block, or underline a heading, where footnotes are shown, by
    /// its whole shape: a quote or table row; a heading (one to six `#` before a space, a tab or the line's end); a
    /// bullet or number before one; a setext underline, divider, or table delimiter row, nothing but its marks.
    private static func mayOpenBlock(_ line: Substring) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else {
            return false
        }
        let isGap = { (character: Character?) in character.map { $0 == " " || $0 == "\t" } ?? true }
        let hashes = trimmed.prefix { $0 == "#" }.count
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }.count
        let marks = trimmed.filter { $0 != " " && $0 != "\t" }
        let single = Set(marks).count == 1 ? marks.first : nil
        return first == ">" || first == "|"
            || (1...6).contains(hashes) && isGap(trimmed.dropFirst(hashes).first)
            || "-*+".contains(first) && isGap(trimmed.dropFirst().first)
            || (1...9).contains(digits) && trimmed.dropFirst(digits).first.map { $0 == "." || $0 == ")" } == true
                && isGap(trimmed.dropFirst(digits + 1).first)
            || single.map { "=-".contains($0) || marks.count >= 3 && "*_".contains($0) } == true
            || marks.contains("-") && marks.allSatisfy { "|:-".contains($0) } && marks.contains { $0 == "|" || $0 == ":" }
    }
}

/// Compares the two readings of a rewrite.
private struct RewriteCheck {
    let transform: (String) -> String?
    let wiki: ((String) -> String?)?
    let oldReferences: ReferenceTable
    let newReferences: ReferenceTable

    func destinationMatches(_ old: String, _ new: String) -> Bool {
        new == old || new == transform(old)
    }

    func definitionsMatch(_ old: ReferenceTable, _ new: ReferenceTable) -> Bool {
        guard old.definitions.count == new.definitions.count else {
            return false
        }
        return old.definitions.allSatisfy { label, definition in
            guard let rewritten = new.definitions[label] else {
                return false
            }
            return rewritten.title == definition.title && destinationMatches(definition.destination, rewritten.destination)
        }
    }

    func contentMatches(_ old: LeafContent, _ new: LeafContent, kind: LeafKind) -> Bool {
        switch (old, new) {
        case (.inline(let before), .inline(let after)):
            return inlineMatches(before, after)
        case (.cells(let before), .cells(let after)):
            return before.count == after.count && zip(before, after).allSatisfy(inlineMatches)
        case (.text(let before), .text(let after)):
            switch kind {
            case .htmlBlock:
                return htmlMatches(before, after)
            case .raw(.referenceDefinition):
                // What a definition says is compared through the reference table; around its destinations, a duplicate
                // the table doesn't hold must read as it did too.
                return definitionTextMatches(before, after)
            case .raw(.footnoteDefinition):
                return footnotesMatch(before, after)
            case .frontMatter where wiki != nil:
                return wikiTextMatches(before, after)
            default:
                return before == after
            }
        default:
            return old == new
        }
    }

    /// Text read as written that may differ only at its wiki links' targets, each as it was or what `wiki` makes of it:
    /// front matter's properties (`up: "[[Projects]]"`).
    private func wikiTextMatches(_ old: String, _ new: String) -> Bool {
        guard old != new else {
            return true
        }
        let oldLinks = MarkdownReferences.wikiLinks(in: old)
        let newLinks = MarkdownReferences.wikiLinks(in: new)
        guard oldLinks.count == newLinks.count else {
            return false
        }
        var oldStart = old.startIndex
        var newStart = new.startIndex
        for (before, after) in zip(oldLinks, newLinks) {
            let oldTarget = String(old[before.target])
            let newTarget = String(new[after.target])
            // YAML's quoting around it (`up: "[[Old]]"`) can't take a quote or backslash it didn't have.
            let quoting = { (target: String) in target.filter { "\"'\\".contains($0) } }
            guard old[oldStart..<before.target.lowerBound] == new[newStart..<after.target.lowerBound],
                  oldTarget == newTarget || wiki?(oldTarget) == newTarget && quoting(newTarget) == quoting(oldTarget) else {
                return false
            }
            oldStart = before.target.upperBound
            newStart = after.target.upperBound
        }
        return old[oldStart...] == new[newStart...]
    }

    /// A link reference definition leaf's text around its destinations, as written; footnotes among the definitions
    /// in it (no blank line between) are compared as footnotes (`footnotesMatch`).
    private func definitionTextMatches(_ old: String, _ new: String) -> Bool {
        guard old != new else {
            return true
        }
        let (oldDefinitions, oldFootnotes) = MarkdownReferences.definitionParts(of: old)
        let (newDefinitions, newFootnotes) = MarkdownReferences.definitionParts(of: new)
        let around = { (text: String) in
            MarkdownReferences.around(MarkdownReferences.definitionDestinations(in: text).map(\.range), in: text)
        }
        guard around(oldDefinitions) == around(newDefinitions), (oldFootnotes == nil) == (newFootnotes == nil) else {
            return false
        }
        return oldFootnotes.map { footnotesMatch($0, newFootnotes ?? "") } ?? true
    }

    /// A footnote definition leaf: raw here, but its links are links where footnotes are shown. Each definition in it
    /// keeps its label as written, and reads as it did but for its destinations.
    private func footnotesMatch(_ old: String, _ new: String) -> Bool {
        guard let oldNotes = MarkdownReferences.footnotes(in: old), let newNotes = MarkdownReferences.footnotes(in: new),
              oldNotes.count == newNotes.count else {
            return old == new
        }
        return zip(oldNotes, newNotes).allSatisfy { before, after in
            guard before.label == after.label else {
                return false
            }
            guard let oldContent = MarkdownReferences.footnoteContent(before.body, references: oldReferences),
                  let newContent = MarkdownReferences.footnoteContent(after.body, references: newReferences) else {
                // One opening with HTML is an HTML block where footnotes are shown, whose tags' files may change; one with
                // code or an escape (an inline tag, then `<img …>` in a code span or fence) may read as a paragraph, compared
                // exactly.
                let opening = before.body.drop { $0 == " " || $0 == "\t" }
                let isHTML = opening.hasPrefix("<") && !opening.contains { $0 == "`" || $0 == "\\" } && !opening.contains("~~~")
                return isHTML ? htmlMatches(String(before.body), String(after.body)) : before.body == after.body
            }
            return inlineMatches(oldContent, newContent)
        }
    }

    private func inlineMatches(_ old: InlineContent, _ new: InlineContent) -> Bool {
        guard old.spans.count == new.spans.count else {
            return false
        }
        let moved: (Int) -> Int
        if old.text == new.text {
            moved = { $0 }
        } else {
            guard let shifts = editShifts(old, new) else {
                return false
            }
            moved = { offset in Self.shifted(offset, by: shifts) }
        }
        return zip(old.spans, new.spans).allSatisfy { before, after in
            guard after.range == moved(before.range.lowerBound)..<moved(before.range.upperBound) else {
                return false
            }
            switch (before.style, after.style) {
            case (.link(let oldLink), .link(let newLink)):
                return oldLink.title == newLink.title && oldLink.form == newLink.form
                    && destinationMatches(oldLink.destination, newLink.destination)
            case (.image(let oldImage), .image(let newImage)):
                // One written as an `<img>` tag is compared as its tag, whose `srcset` the image itself doesn't keep.
                let tagsMatch = switch (oldImage.htmlTag, newImage.htmlTag) {
                case (nil, nil): true
                case (let oldTag?, let newTag?): oldTag == newTag || htmlMatches(oldTag, newTag)
                default: false
                }
                return tagsMatch && oldImage.alt == newImage.alt && oldImage.title == newImage.title && oldImage.width == newImage.width
                    && oldImage.height == newImage.height && destinationMatches(oldImage.source, newImage.source)
            default:
                return before.style == after.style
            }
        }
    }

    /// A run of a block's text an edit may change: an inline tag shown as written, or a wiki link's target (`wiki`).
    private struct Piece {
        let range: Range<Int>
        let wiki: String?
    }

    /// `content`'s pieces, in order: its inline tags shown as written, and, with `wiki`, its wiki links' targets.
    private func pieces(of content: InlineContent) -> [Piece] {
        let tags = content.spans.filter { if case .raw = $0.style { true } else { false } }.map { Piece(range: $0.range, wiki: nil) }
        let links = wiki == nil ? [] : MarkdownReferences.wikiTargets(in: content).map { Piece(range: $0.range, wiki: $0.target) }
        return (tags + links).sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Where the runs an edit may change make the text longer or shorter: an inline tag shown as written (`<audio src>`),
    /// whose link attributes alone may differ, and a wiki link's target, as it was or what `wiki` makes of it. Each
    /// run's end in `old`, with the change in length up to there; `nil` if anything else differs.
    private func editShifts(_ old: InlineContent, _ new: InlineContent) -> [(end: Int, delta: Int)]? {
        let oldText = Array(old.text.utf16)
        let newText = Array(new.text.utf16)
        let oldPieces = pieces(of: old)
        let newPieces = pieces(of: new)
        guard oldPieces.count == newPieces.count else {
            return nil
        }
        var shifts: [(end: Int, delta: Int)] = []
        var delta = 0
        var compared = 0
        for (before, after) in zip(oldPieces, newPieces) {
            guard (before.wiki == nil) == (after.wiki == nil), before.range.lowerBound >= compared, before.range.upperBound <= oldText.count,
                  after.range.lowerBound == before.range.lowerBound + delta, after.range.upperBound <= newText.count,
                  oldText[compared..<before.range.lowerBound] == newText[(compared + delta)..<after.range.lowerBound] else {
                return nil
            }
            if let oldTarget = before.wiki, let newTarget = after.wiki {
                guard oldTarget == newTarget || wiki?(oldTarget) == newTarget else {
                    return nil
                }
            } else {
                let oldTag = String(decoding: oldText[before.range], as: UTF16.self)
                let newTag = String(decoding: newText[after.range], as: UTF16.self)
                guard oldTag == newTag || htmlMatches(oldTag, newTag) else {
                    return nil
                }
            }
            delta += after.range.count - before.range.count
            shifts.append((before.range.upperBound, delta))
            compared = before.range.upperBound
        }
        guard oldText.count + delta == newText.count, oldText[compared...] == newText[(compared + delta)...] else {
            return nil
        }
        return shifts
    }

    /// `offset` in the old text, in the new one: moved by the change in length of every tag ending at or before it.
    private static func shifted(_ offset: Int, by shifts: [(end: Int, delta: Int)]) -> Int {
        var low = 0
        var high = shifts.count
        while low < high {
            let middle = (low + high) / 2
            if shifts[middle].end <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return offset + (low == 0 ? 0 : shifts[low - 1].delta)
    }

    /// An HTML block's source: the same text between tags, and the same tags, whose link attributes alone may differ.
    private func htmlMatches(_ old: String, _ new: String) -> Bool {
        let oldTags = HTMLTokenizer.tags(old)
        let newTags = HTMLTokenizer.tags(new)
        guard oldTags.count == newTags.count, between(oldTags, in: old) == between(newTags, in: new) else {
            return false
        }
        return zip(oldTags, newTags).allSatisfy { before, after in
            let oldTag = before.tag
            let newTag = after.tag
            guard oldTag.source != newTag.source else {
                return true
            }
            let links = MarkdownReferences.linkAttributes(of: oldTag)
            guard oldTag.name == newTag.name, oldTag.isClosing == newTag.isClosing, !links.isEmpty,
                  oldTag.attributes.count == newTag.attributes.count else {
                return false
            }
            return zip(oldTag.attributes, newTag.attributes).allSatisfy { oldAttribute, newAttribute in
                guard oldAttribute.name.caseInsensitiveCompare(newAttribute.name) == .orderedSame else {
                    return false
                }
                let name = oldAttribute.name.lowercased()
                guard links.contains(name) else {
                    return oldAttribute.value == newAttribute.value
                }
                let oldValue = oldAttribute.value.map { HTMLEntities.decode(Substring($0)) } ?? ""
                let newValue = newAttribute.value.map { HTMLEntities.decode(Substring($0)) } ?? ""
                return name == "srcset" ? srcsetMatches(oldValue, newValue) : destinationMatches(oldValue, newValue)
            }
        }
    }

    /// A `srcset`: the same text around its URLs (descriptors and commas), each URL as it was or rewritten.
    private func srcsetMatches(_ old: String, _ new: String) -> Bool {
        let oldURLs = MarkdownReferences.srcsetURLs(in: old, old.startIndex..<old.endIndex)
        let newURLs = MarkdownReferences.srcsetURLs(in: new, new.startIndex..<new.endIndex)
        guard oldURLs.count == newURLs.count, around(oldURLs, in: old) == around(newURLs, in: new) else {
            return false
        }
        return zip(oldURLs, newURLs).allSatisfy { destinationMatches(String(old[$0]), String(new[$1])) }
    }

    /// The text around `ranges`, in order.
    private func around(_ ranges: [Range<String.Index>], in text: String) -> [Substring] {
        MarkdownReferences.around(ranges, in: text)
    }

    /// The text around `tags`.
    private func between(_ tags: [(range: Range<String.Index>, tag: HTMLTag)], in html: String) -> [Substring] {
        around(tags.map(\.range), in: html)
    }
}

extension MarkdownReferences {
    /// The text around `ranges`, in order.
    static func around(_ ranges: [Range<String.Index>], in text: String) -> [Substring] {
        var pieces: [Substring] = []
        var start = text.startIndex
        for range in ranges {
            pieces.append(text[start..<range.lowerBound])
            start = range.upperBound
        }
        pieces.append(text[start...])
        return pieces
    }
}
