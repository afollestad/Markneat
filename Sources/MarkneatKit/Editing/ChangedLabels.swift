import Foundation

/// The link labels and footnote keys whose reading an edit to definitions changed (`ReferenceTable.labels(changedFrom:)`,
/// `footnotes(changedFrom:)`), with the words that rule out most leaves naming none (`LabelWords`), found once for a
/// view to go through its blocks with (`MarkdownDocument.names(_:at:)`): read whole, a block of megabytes took a third
/// of a second a keystroke in a note's label.
public struct ChangedLabels {
    private let links: Set<String>
    private let notes: Set<String>
    private let linkWords: LabelWords?
    private let noteWords: LabelWords?

    /// What `new` reads otherwise than `old`.
    public init(_ new: ReferenceTable, from old: ReferenceTable) {
        links = new.labels(changedFrom: old)
        notes = new.footnotes(changedFrom: old)
        linkWords = links.isEmpty ? nil : LabelWords(links)
        noteWords = notes.isEmpty ? nil : LabelWords(notes)
    }

    public var isEmpty: Bool { links.isEmpty && notes.isEmpty }

    fileprivate func named(by leaf: Leaf, in document: MarkdownDocument) -> Bool {
        if leaf.kind == .raw(.footnoteDefinition) {
            // Shown rendered, a note reads its links and markers through the definitions (`MarkdownDocument.notes(in:)`).
            let text = Array(LeafContentReader.content(of: leaf, in: document).asText.utf8)
            return InlineParser.namesLabel(in: text) { links.contains($0) || notes.contains($0) }
        }
        return !links.isEmpty && document.names(links, in: leaf, words: linkWords)
            || !notes.isEmpty && document.namesFootnote(notes, in: leaf, words: noteWords)
    }
}

extension MarkdownDocument {
    /// Whether the leaf at `index` may read differently for `changed`: an untouched one names one of its labels, an edited
    /// one links through one or holds a marker or `[^label]` text naming one of its notes, and a note's text brackets one.
    public func names(_ changed: ChangedLabels, at index: Int) -> Bool {
        changed.named(by: leaves[index], in: self)
    }
}
