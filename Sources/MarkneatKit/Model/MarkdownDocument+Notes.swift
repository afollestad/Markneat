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
}
