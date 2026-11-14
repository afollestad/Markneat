import Foundation

extension MarkdownReferences {
    /// Whether `new` reads exactly as `old`, block for block, apart from link and image destinations, each of which is
    /// either as it was or what `transform` makes of it. Anything else an edit changed (text in a code span or block, a
    /// block's kind, a title) fails it.
    static func readsAsRewrite(of old: MarkdownDocument, _ new: MarkdownDocument, transform: (String) -> String?) -> Bool {
        withoutActuallyEscaping(transform) { transform in
            readsAsRewrite(of: old, new, check: RewriteCheck(transform: transform))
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
}

/// Compares the two readings of a rewrite.
private struct RewriteCheck {
    let transform: (String) -> String?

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
            default:
                return before == after
            }
        default:
            return old == new
        }
    }

    private func inlineMatches(_ old: InlineContent, _ new: InlineContent) -> Bool {
        guard old.text == new.text, old.spans.count == new.spans.count else {
            return false
        }
        return zip(old.spans, new.spans).allSatisfy { before, after in
            guard before.range == after.range else {
                return false
            }
            switch (before.style, after.style) {
            case (.link(let oldLink), .link(let newLink)):
                return oldLink.title == newLink.title && oldLink.form == newLink.form
                    && destinationMatches(oldLink.destination, newLink.destination)
            case (.image(let oldImage), .image(let newImage)):
                return oldImage.alt == newImage.alt && oldImage.title == newImage.title && oldImage.width == newImage.width
                    && oldImage.height == newImage.height && destinationMatches(oldImage.source, newImage.source)
            default:
                return before.style == after.style
            }
        }
    }

    /// An HTML block's source: the same text between tags, and the same tags, whose `src` or `href` alone may differ.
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
            guard oldTag.name == newTag.name, oldTag.isClosing == newTag.isClosing, let attribute = MarkdownReferences.linkAttribute(of: oldTag),
                  oldTag.attributes.count == newTag.attributes.count else {
                return false
            }
            return zip(oldTag.attributes, newTag.attributes).allSatisfy { oldAttribute, newAttribute in
                guard oldAttribute.name.caseInsensitiveCompare(newAttribute.name) == .orderedSame else {
                    return false
                }
                guard oldAttribute.name.caseInsensitiveCompare(attribute) == .orderedSame else {
                    return oldAttribute.value == newAttribute.value
                }
                let oldValue = oldAttribute.value.map { HTMLEntities.decode(Substring($0)) } ?? ""
                let newValue = newAttribute.value.map { HTMLEntities.decode(Substring($0)) } ?? ""
                return destinationMatches(oldValue, newValue)
            }
        }
    }

    /// The text around `tags`.
    private func between(_ tags: [(range: Range<String.Index>, tag: HTMLTag)], in html: String) -> [Substring] {
        var pieces: [Substring] = []
        var start = html.startIndex
        for (range, _) in tags {
            pieces.append(html[start..<range.lowerBound])
            start = range.upperBound
        }
        pieces.append(html[start...])
        return pieces
    }
}
