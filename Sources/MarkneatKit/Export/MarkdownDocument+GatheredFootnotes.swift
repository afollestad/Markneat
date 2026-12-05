import Foundation

extension MarkdownDocument {
    /// The document as paper shows its footnotes (print, PDF, a file's thumbnail) and as a rich-text copy pastes them:
    /// each marker as its note's number, and the notes taken from where they're written and listed after the text under
    /// a rule, numbered and ordered as an exported page's are (`footnoteNotes(keepingUnreferenced:sources:)`, which takes
    /// both arguments). Paper leaves out a note nothing names; a copy keeps it, and gives as `sources` the notes it names
    /// but doesn't hold (`DocumentFragment.footnoteSources()`). `rule` is that rule's block, which pages keep with the
    /// first note; `nil` with no note to show.
    ///
    /// For showing only, never to edit or save: its markers are labelled with numbers that nothing defines, where an
    /// edit would turn each back to text, and `references` still holds the labels of the notes taken out.
    public func gatheringFootnotes(
        keepingUnreferenced: Bool = false,
        sources: [String: String] = [:]
    ) -> (document: MarkdownDocument, rule: BlockID?) {
        guard !references.footnotes.isEmpty else {
            return (self, nil)
        }
        let gathered = footnoteNotes(keepingUnreferenced: keepingUnreferenced, sources: sources)
        var document = self
        var notes: [Int] = []
        for (index, leaf) in leaves.enumerated() {
            if leaf.kind == .raw(.footnoteDefinition) {
                if !footnoteLabels(of: leaf).isEmpty {
                    notes.append(index)
                }
            } else if namesFootnote(references.footnotes, in: leaf, words: nil) {
                let content = content(at: index)
                let numbered = content.numberingFootnotes(gathered)
                if numbered != content {
                    document.replaceContent(at: index, with: numbered, keepingPrefixes: true, rereadingDefinitions: false)
                }
            }
        }
        // Without reading the definitions again, which would find the numbers undefined.
        for index in notes.reversed() {
            document.removeLeaves(index..<(index + 1), rereadingDefinitions: false)
        }
        guard !gathered.notes.isEmpty else {
            return (document, nil)
        }
        // The empty paragraph the editor keeps at the end for the caret would stand between the text and the rule.
        document.removeLeaves(document.unwrittenStart..<document.leaves.count, rereadingDefinitions: false)
        // A rule the text ends in, which a writer put above their notes, is the notes' (`FootnoteLinks.separator`).
        let written = document.leaves.last.flatMap { $0.kind == .thematicBreak && $0.containers.depth == 0 ? $0 : nil }
        let rule = written ?? document.newLeaf(.thematicBreak, containers: .root, content: .none)
        var new = written == nil ? [rule] : []
        let list = document.makeIdentifier()
        for note in gathered.notes {
            let marker = ListMarker.ordered(start: 1, number: note.number, delimiter: UInt8(ascii: "."))
            let item = ListItemFrame(
                itemID: document.makeIdentifier(),
                listID: list,
                marker: marker,
                task: nil,
                contentIndent: ContainerPrefixes.width(of: marker) + 1,
                isTight: false
            )
            let containers = ContainerPath([.listItem(item)])
            let blocks = document.newLeaves(of: note.blocks, inside: containers) { $0.numberingFootnotes(gathered) }
            // A note saying nothing still takes its number, which the items' count gives the ones after it.
            new += blocks.isEmpty ? [document.newLeaf(.paragraph, containers: containers, content: .inline(InlineContent()))] : blocks
        }
        document.insertLeaves(new, at: document.leaves.count, rereadingDefinitions: false)
        return (document, rule.id)
    }
}

private extension LeafContent {
    /// This content with each footnote marker labelled with the number `notes` gives its note.
    func numberingFootnotes(_ notes: FootnoteNotes) -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.numberingFootnotes(notes))
        case .cells(let cells):
            .cells(cells.map { $0.numberingFootnotes(notes) })
        case .text, .none:
            self
        }
    }
}

private extension InlineContent {
    func numberingFootnotes(_ notes: FootnoteNotes) -> InlineContent {
        var content = self
        var numbered: [Range<Int>] = []
        for (index, span) in spans.enumerated() {
            if case .footnoteReference(let label) = span.style, let number = notes.number(of: label), String(number) != label {
                content.spans[index].style = .footnoteReference(label: String(number))
                numbered.append(span.range)
            }
        }
        // A run's source still writes the label, where the copy is written as Markdown (a table row in rich text).
        content.origins.removeAll { origin in numbered.contains { $0.overlaps(origin.displayRange) } }
        return content
    }
}
