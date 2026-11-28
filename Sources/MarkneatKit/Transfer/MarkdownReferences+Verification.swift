import Foundation

extension MarkdownReferences {
    /// Whether `new` reads exactly as `old`, block for block, apart from link and image destinations, each of which is
    /// either as it was or what `transform` makes of it. Anything else an edit changed (text in a code span or block, a
    /// block's kind, a title) fails it.
    static func readsAsRewrite(of old: MarkdownDocument, _ new: MarkdownDocument, transform: (String) -> String?) -> Bool {
        withoutActuallyEscaping(transform) { transform in
            readsAsRewrite(of: old, new, check: RewriteCheck(transform: transform, oldReferences: old.references, newReferences: new.references))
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
    /// indented code, past the footnote's own four columns, on its first line with text, as later ones continue a
    /// paragraph; and, on a later line indented as the footnote's content is, a list item, quote, heading, table row,
    /// or divider.
    static func footnoteContent(_ body: Substring, references: ReferenceTable) -> InlineContent? {
        var isFirst = true
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let opening = line.drop { $0 == " " || $0 == "\t" }
            guard !opening.isEmpty else {
                continue
            }
            if opening.hasPrefix("<") || opening.hasPrefix("```") || opening.hasPrefix("~~~") || isFirst && indent >= 8
                || !isFirst && indent >= 4 && opensBlock(opening) {
                return nil
            }
            isFirst = false
        }
        return InlineParser.parse(Array(body.utf8), references: references)
    }

    /// Whether `line`, its indentation dropped, opens a block that ends a paragraph before it: a list item, quote,
    /// heading, table row, or divider.
    private static func opensBlock(_ line: Substring) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") || line.hasPrefix(">") || line.hasPrefix("|")
            || line.hasPrefix("#") {
            return true
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, let marker = line.dropFirst(digits.count).first, marker == "." || marker == ")" {
            return true
        }
        let marks = line.filter { $0 != " " && $0 != "\t" }
        return marks.count >= 3 && Set(marks).count == 1 && "-*_".contains(marks.first ?? " ")
    }
}

/// Compares the two readings of a rewrite.
private struct RewriteCheck {
    let transform: (String) -> String?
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
                // What a definition says is compared through the reference table.
                return true
            case .raw(.footnoteDefinition):
                return footnotesMatch(before, after)
            default:
                return before == after
            }
        default:
            return old == new
        }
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
                return before.body == after.body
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
            guard let shifts = rawTagShifts(old, new) else {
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

    /// Where an inline tag shown as written (`<audio src>`), whose link attribute alone may differ, makes the text longer
    /// or shorter: each tag's end in `old`, with the change in length up to there. `nil` if anything else differs.
    private func rawTagShifts(_ old: InlineContent, _ new: InlineContent) -> [(end: Int, delta: Int)]? {
        let oldText = Array(old.text.utf16)
        let newText = Array(new.text.utf16)
        let tags = zip(old.spans, new.spans)
            .filter { if case .raw = $0.0.style { true } else { false } }
            .sorted { $0.0.range.lowerBound < $1.0.range.lowerBound }
        var shifts: [(end: Int, delta: Int)] = []
        var delta = 0
        var compared = 0
        for (before, after) in tags {
            guard case .raw = after.style, before.range.lowerBound >= compared, before.range.upperBound <= oldText.count,
                  after.range.lowerBound == before.range.lowerBound + delta, after.range.upperBound <= newText.count,
                  oldText[compared..<before.range.lowerBound] == newText[(compared + delta)..<after.range.lowerBound] else {
                return nil
            }
            let oldTag = String(decoding: oldText[before.range], as: UTF16.self)
            let newTag = String(decoding: newText[after.range], as: UTF16.self)
            guard oldTag == newTag || htmlMatches(oldTag, newTag) else {
                return nil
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
        var pieces: [Substring] = []
        var start = text.startIndex
        for range in ranges {
            pieces.append(text[start..<range.lowerBound])
            start = range.upperBound
        }
        pieces.append(text[start...])
        return pieces
    }

    /// The text around `tags`.
    private func between(_ tags: [(range: Range<String.Index>, tag: HTMLTag)], in html: String) -> [Substring] {
        around(tags.map(\.range), in: html)
    }
}
