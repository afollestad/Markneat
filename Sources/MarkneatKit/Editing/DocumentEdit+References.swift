import Foundation

/// Link reference definitions as edits change them. `references` is read at parse; an edit to a definition leaf (its
/// label, destination or title, or the leaf added, removed, or read as another sort of definition) reads it again here,
/// so links elsewhere resolve as the file will, and saving doesn't find the definitions changed and parse the whole
/// file again (`Writer.finish`).
extension MarkdownDocument {
    /// Reads `references` again from the definition leaves, as saving reads them back from what it wrote
    /// (`Writer.references(in:)`), and updates the leaves whose links change with it: an untouched leaf's measures (its
    /// content follows `references` by itself), an edited one's reference links.
    mutating func definitionsChanged() {
        var table = ReferenceTable()
        var edited: [Int] = []
        for (index, leaf) in leaves.enumerated() {
            if leaf.kind == .raw(.referenceDefinition) {
                table.add(CMarkReferences.leadingDefinitions(in: definitionText(of: leaf)[...]))
            }
            if case .edited = leaf.body {
                edited.append(index)
            }
        }
        let changed = table.labels(changedFrom: references)
        guard !changed.isEmpty else {
            return
        }
        // An untouched leaf's measures change only with a label defined on one side and not the other (its brackets
        // then show, or stop showing); a new destination or title changes nothing it shows, so typing one reads no
        // untouched leaf.
        let shown = changed.filter { (table.definitions[$0] == nil) != (references.definitions[$0] == nil) }
        references = table
        var updates: [(Int, Leaf)] = []
        if shown.isEmpty {
            for index in edited {
                if let relinked = relinked(leaves[index], changing: changed, shown: shown) {
                    updates.append((index, relinked))
                }
            }
        } else {
            for (index, leaf) in leaves.enumerated() {
                if let relinked = relinked(leaf, changing: changed, shown: shown) {
                    updates.append((index, relinked))
                }
            }
        }
        for (index, leaf) in updates {
            leaves[index] = leaf
        }
    }

    /// The sort of definition an edited footnote or reference definition leaf holding `content` is now, as parsing
    /// would read it, or `nil` when it reads as neither (saving then finds a paragraph, and parses the file again).
    static func definitionReason(of content: LeafContent) -> RawReason? {
        let text = definitionText(of: content.asText)
        if BlockWalker.startsFootnoteDefinition(text) {
            return .footnoteDefinition
        }
        return CMarkReferences.leadingDefinitions(in: text[...]).isEmpty ? nil : .referenceDefinition
    }

    /// A definition leaf's text as a paragraph's content: past its containers' prefixes and each line's indentation.
    private func definitionText(of leaf: Leaf) -> [UInt8] {
        switch leaf.body {
        case .source(let range):
            ContentExtractor(source: source).extract(kind: .paragraph, containers: leaf.containers, range: range).text
        case let .moved(range, prefixedFor):
            ContentExtractor(source: source).extract(kind: .paragraph, containers: prefixedFor, range: range).text
        case .edited(let edited):
            Self.definitionText(of: edited.content.asText)
        }
    }

    /// Edited raw text as saving writes it and reads it back as a paragraph's content, without each line's indentation.
    private static func definitionText(of text: String) -> [UInt8] {
        let lines = Array(text.utf8).split(separator: 10, omittingEmptySubsequences: false)
        return Array(lines.map { $0.drop { $0 == 32 || $0 == 9 } }.joined(separator: [10]))
    }

    /// Whether the leaf at `index` may read differently once the definitions of `labels` change
    /// (`ReferenceTable.labels(changedFrom:)`): an untouched one names one of them in brackets, or an edited one links
    /// through one.
    public func namesReference(to labels: Set<String>, at index: Int) -> Bool {
        names(labels, in: leaves[index])
    }

    private func names(_ labels: Set<String>, in leaf: Leaf) -> Bool {
        switch leaf.kind {
        case .paragraph, .heading, .tableRow:
            break
        default:
            return false
        }
        switch leaf.body {
        case .source(let range), .moved(let range, _):
            // Only a bracket can name a label; most leaves have none to read.
            guard source.bytes[range].contains(UInt8(ascii: "[")), let text = LeafContentReader.extractedText(of: leaf, in: self) else {
                return false
            }
            return InlineParser.namesLabel(in: Array(text.utf8), where: labels.contains)
        case .edited(let edited):
            return edited.content.linksThrough(labels)
        }
    }

    /// `leaf` brought up to date with definitions that changed for `labels`, or `nil` when they change nothing it holds.
    /// `shown` holds those of `labels` defined on one side only, the ones an untouched leaf's measures follow.
    private func relinked(_ leaf: Leaf, changing labels: Set<String>, shown: Set<String>) -> Leaf? {
        let untouched = if case .edited = leaf.body { false } else { true }
        guard names(untouched ? shown : labels, in: leaf) else {
            return nil
        }
        var leaf = leaf
        switch leaf.body {
        case .source, .moved:
            let summary = Self.summary(of: LeafContentReader.content(of: leaf, in: self))
            guard summary != leaf.summary else {
                return nil
            }
            leaf.summary = summary
        case .edited(let edited):
            let content = edited.content.relinking(labels, through: references)
            guard content != edited.content else {
                return nil
            }
            leaf.body = .edited(EditedBody(content: content, prefixes: edited.prefixes, hiddenCells: edited.hiddenCells, writtenIn: edited.writtenIn))
        }
        return leaf
    }
}

extension ReferenceTable {
    /// The (normalized) labels this table defines otherwise than `old`, or that only one of them defines.
    public func labels(changedFrom old: ReferenceTable) -> Set<String> {
        guard sources != old.sources else {
            return []
        }
        var changed = Set(sources.keys.filter { old.sources[$0] != sources[$0] })
        changed.formUnion(old.sources.keys.filter { sources[$0] == nil })
        return changed
    }
}

private extension LeafContent {
    func linksThrough(_ labels: Set<String>) -> Bool {
        switch self {
        case .inline(let inline):
            inline.linksThrough(labels)
        case .cells(let cells):
            cells.contains { $0.linksThrough(labels) }
        default:
            false
        }
    }

    /// This content with its reference links and images to `labels` following their definitions in `references`. One
    /// whose definition went keeps its destination and label: saving writes it inline while the label is undefined
    /// (`InlineSerializer.linkForm`), so it reads back as the same link, and as a reference again once it's defined.
    func relinking(_ labels: Set<String>, through references: ReferenceTable) -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.relinking(labels, through: references))
        case .cells(let cells):
            .cells(cells.map { $0.relinking(labels, through: references) })
        default:
            self
        }
    }
}

private extension InlineContent {
    func linksThrough(_ labels: Set<String>) -> Bool {
        spans.contains { span in
            label(of: span).map { labels.contains(ReferenceTable.normalize($0)) } ?? false
        }
    }

    func relinking(_ labels: Set<String>, through references: ReferenceTable) -> InlineContent {
        var content = self
        for (index, span) in spans.enumerated() {
            guard let label = label(of: span), labels.contains(ReferenceTable.normalize(label)) else {
                continue
            }
            let definition = references.definition(for: label)
            switch span.style {
            case .link(var link):
                guard let definition else {
                    continue
                }
                link.destination = definition.destination
                link.title = definition.title
                content.spans[index].style = .link(link)
            case .image(var image):
                guard let definition else {
                    continue
                }
                image.source = definition.destination
                image.title = definition.title
                content.spans[index].style = .image(image)
            default:
                break
            }
        }
        return content
    }

    /// The label a reference link or image at `span` resolves through. An image records none, so it's read from the
    /// source it keeps (`![alt][label]`, `![alt][]`, `![alt]`); one inside another run keeps only that run's, and is
    /// left as it shows.
    func label(of span: InlineSpan) -> String? {
        switch span.style {
        case .link(let link):
            if case .reference(let label) = link.form {
                return label
            }
            return nil
        case .image:
            // At the paragraph's end, the source keeps the blanks the parser trimmed.
            let source = origins.first { $0.displayRange == span.range }?.source.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard let source, source.hasPrefix("!["), !source.contains("](") else {
                return nil
            }
            return InlineBuilder.referenceLabel(in: String(source.dropFirst()))
        default:
            return nil
        }
    }
}
