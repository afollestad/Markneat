import Foundation

/// One footnote a definition leaf holds, read for showing: its label as written and what it says, as blocks.
public struct FootnoteNote: Sendable {
    public let label: String
    public let blocks: MarkdownDocument
}

extension MarkdownDocument {
    /// The notes footnote leaf `leaf` defines, in order, each read as its blocks against this document's references
    /// (`FootnoteDefinition.blocks(references:)`); `nil` where its text reads as something besides notes: it defines none
    /// (an edit left it unfinished), holds text before its first, or one reads otherwise on its own than cmark-gfm reads it.
    public func notes(in leaf: Leaf) -> [FootnoteNote]? {
        guard leaf.kind == .raw(.footnoteDefinition), !footnoteLabels(of: leaf).isEmpty,
              case .text(let text) = LeafContentReader.content(of: leaf, in: self) else {
            return nil
        }
        let definitions = FootnoteReader.definitions(in: text)
        guard definitions.first?.opening.lowerBound == text.startIndex else {
            return nil
        }
        var notes: [FootnoteNote] = []
        for definition in definitions {
            guard let blocks = definition.blocks(references: references) else {
                return nil
            }
            notes.append(FootnoteNote(label: String(definition.label), blocks: blocks))
        }
        return notes
    }

    /// Where each footnote `leaf` defines opens in its text (`[^label]:`, in UTF-16 units), with its label as written:
    /// what VoiceOver presses to go back to where the note is named.
    public func footnoteOpenings(in leaf: Leaf) -> [(label: String, range: Range<Int>)] {
        guard leaf.kind == .raw(.footnoteDefinition), !footnoteLabels(of: leaf).isEmpty,
              case .text(let text) = LeafContentReader.content(of: leaf, in: self) else {
            return []
        }
        return FootnoteReader.definitions(in: text).compactMap { definition in
            guard let bracket = text[definition.opening].firstIndex(of: "[") else {
                return nil
            }
            let start = text.utf16.distance(from: text.startIndex, to: bracket)
            return (String(definition.label), start..<(start + definition.label.utf16.count + 4))
        }
    }
}

/// Going between a footnote's markers and its note.
extension MarkdownDocument {
    /// The leaf defining footnote `label`: the first that does, as a link's first definition wins. `nil` for a label no
    /// leaf defines.
    public func footnoteDefinition(of label: String) -> Int? {
        let key = ReferenceTable.footnoteKey(for: label)
        guard references.footnotes.contains(key) else {
            return nil
        }
        var found: Int?
        leaves.forEach(holding: \.definitions) { index, leaf in
            if found == nil, footnoteLabels(of: leaf).contains(where: { ReferenceTable.footnoteKey(for: String(utf8: $0)) == key }) {
                found = index
            }
        }
        return found
    }

    /// Just past the first marker naming footnote `label`, in a paragraph, heading or table row, where a note's link back
    /// leads; `nil` when nothing names it. A marker in another note's text isn't looked for: that text is the note's
    /// source, with no marker in it to put a caret after.
    public func firstFootnoteReference(to label: String) -> DocumentPosition? {
        let key = ReferenceTable.footnoteKey(for: label)
        let keys: Set<String> = [key]
        let words = LabelWords(keys)
        for (index, leaf) in leaves.enumerated() where namesFootnote(keys, in: leaf, words: words) {
            var start = 0
            for inline in content(at: index).inlineParts {
                let marker = inline.spans.first { span in
                    if case .footnoteReference(let named) = span.style {
                        return ReferenceTable.footnoteKey(for: named) == key
                    }
                    return false
                }
                if let marker {
                    return DocumentPosition(index: index, offset: start + marker.range.upperBound)
                }
                start += inline.length + PlainTextProjection.cellSeparator.utf16.count
            }
        }
        return nil
    }
}

extension LeafContent {
    /// Its inline texts: a paragraph's or heading's one, a table row's cells, in the order its display text joins them
    /// (by `PlainTextProjection.cellSeparator`).
    var inlineParts: [InlineContent] {
        switch self {
        case .inline(let inline):
            [inline]
        case .cells(let cells):
            cells
        case .text, .none:
            []
        }
    }
}
