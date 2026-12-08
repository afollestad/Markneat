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

    /// A loop over the notes the leaves hold, for the reason `forEachReading` is one, each pair read as it comes off.
    private static func readsAsRewrite(of old: MarkdownDocument, _ new: MarkdownDocument, check: RewriteCheck) -> Bool {
        var notes: [RewriteCheck.Notes] = []
        var next: (old: MarkdownDocument, new: MarkdownDocument)? = (old, new)
        while let (old, new) = next {
            guard old.leaves.count == new.leaves.count, check.definitionsMatch(old.references, new.references) else {
                return false
            }
            for (oldLeaf, newLeaf) in zip(old.leaves, new.leaves) {
                guard sameKind(oldLeaf.kind, newLeaf.kind) else {
                    return false
                }
                let before = LeafContentReader.content(of: oldLeaf, in: old)
                let after = LeafContentReader.content(of: newLeaf, in: new)
                guard check.contentMatches(before, after, kind: oldLeaf.kind, notes: &notes) else {
                    return false
                }
            }
            next = notes.popLast().map {
                ($0.old.blocksAsWritten(references: check.oldReferences), $0.new.blocksAsWritten(references: check.newReferences))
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

    /// A link reference definitions leaf's footnotes, and its definitions, each line with the definition or footnote it
    /// opens or continues (cmark, footnotes off, reads a footnote among definitions, with no blank line between, as
    /// another definition); `footnotes` is `nil` if there are none. A label counts past any indentation; a footnote's
    /// later lines keep theirs, as it reads them. A footnote whose label holds a space (`[^my note]:`) is no definition to
    /// cmark, so it ends the leaf rather than joining it.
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

    /// Calls `body` with `document`, then with each note its footnote definitions hold, read as blocks, a document of
    /// its own (`FootnoteDefinition.blocksAsWritten`), `isNote` set, and so on into a definition a note holds: every
    /// document whose leaves say what `document` shows, so a link in a note's list or later paragraph is counted as a
    /// link. What such a leaf says before its first note (`footnoteLead`) goes to `paragraph`. In no set order; a loop, not
    /// recursion: notes opened in notes (`[^1]: [^2]: …`) nest without limit, past a task thread's stack.
    static func forEachReading(
        in document: MarkdownDocument,
        _ body: (_ read: MarkdownDocument, _ isNote: Bool) -> Void,
        paragraph: (InlineContent) -> Void
    ) {
        // Each note read as it comes off, not when found, which would hold every note's parse at once.
        var pending: [(note: FootnoteDefinition, references: ReferenceTable)] = []
        var next: (document: MarkdownDocument, isNote: Bool)? = (document, false)
        while let (document, isNote) = next {
            body(document, isNote)
            document.leaves.forEach(holding: \.definitions) { _, leaf in
                // A link definitions leaf's footnotes, after its definitions, are footnotes too.
                guard leaf.kind == .raw(.footnoteDefinition) || leaf.kind == .raw(.referenceDefinition),
                      case .text(let text) = LeafContentReader.content(of: leaf, in: document),
                      let notes = leaf.kind == .raw(.footnoteDefinition) ? text : footnotePart(of: text) else {
                    return
                }
                let definitions = FootnoteReader.definitions(in: notes)
                if let lead = footnoteLead(of: notes, before: definitions, references: document.references) {
                    paragraph(lead)
                }
                pending += definitions.map { ($0, document.references) }
            }
            next = pending.popLast().map { ($0.note.blocksAsWritten(references: $0.references), true) }
        }
    }

    /// What a footnote definition leaf's text says before the first of its `definitions`, the whole of it with none: a
    /// label holding a space (`[^my note]: …`) defines nothing, and reads as a paragraph's text where footnotes are
    /// shown. `nil` for a leaf that opens with a definition, as nearly all do.
    static func footnoteLead(of text: String, before definitions: [FootnoteDefinition], references: ReferenceTable) -> InlineContent? {
        let end = definitions.first?.opening.lowerBound ?? text.endIndex
        return end == text.startIndex ? nil : InlineParser.parse(Array(text[..<end].utf8), references: references)
    }
}

/// Compares the two readings of a rewrite.
private struct RewriteCheck {
    typealias Notes = (old: FootnoteDefinition, new: FootnoteDefinition)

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

    /// Whether the leaves read alike; the notes a definition leaf holds go to `notes`, for the caller to compare as documents.
    func contentMatches(_ old: LeafContent, _ new: LeafContent, kind: LeafKind, notes: inout [RewriteCheck.Notes]) -> Bool {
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
                return definitionTextMatches(before, after, notes: &notes)
            case .raw(.footnoteDefinition):
                return footnotesMatch(before, after, notes: &notes)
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
    private func definitionTextMatches(_ old: String, _ new: String, notes: inout [RewriteCheck.Notes]) -> Bool {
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
        guard let oldFootnotes else {
            return true
        }
        return footnotesMatch(oldFootnotes, newFootnotes ?? "", notes: &notes)
    }

    /// A footnote definition leaf: raw here, but its links are links where footnotes are shown. Each note in it keeps its
    /// opening as written and goes to `notes`, whose blocks (`FootnoteDefinition.blocksAsWritten`) must read as they did but
    /// for their destinations (`readsAsRewrite`); what the leaf says before its first note (`footnoteLead`) must too.
    private func footnotesMatch(_ old: String, _ new: String, notes: inout [RewriteCheck.Notes]) -> Bool {
        // Most leaves, which no edit touched: the links their notes take from definitions are compared with those.
        guard old != new else {
            return true
        }
        let oldNotes = FootnoteReader.definitions(in: old)
        let newNotes = FootnoteReader.definitions(in: new)
        let oldLead = MarkdownReferences.footnoteLead(of: old, before: oldNotes, references: oldReferences)
        let newLead = MarkdownReferences.footnoteLead(of: new, before: newNotes, references: newReferences)
        guard oldNotes.count == newNotes.count, (oldLead == nil) == (newLead == nil) else {
            return false
        }
        if let oldLead, let newLead, !inlineMatches(oldLead, newLead) {
            return false
        }
        guard zip(oldNotes, newNotes).allSatisfy({ before, after in old[before.opening] == new[after.opening] }) else {
            return false
        }
        notes += zip(oldNotes, newNotes).map { ($0, $1) }
        return true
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
