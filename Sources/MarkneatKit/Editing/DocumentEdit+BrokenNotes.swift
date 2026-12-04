import Foundation

/// A footnote running on past its first paragraph that an edit left opening no note: the blocks the file then reads it
/// as, which a save expects (`Writer.expectedBlocks`) and the writer fences code after (`Writer.followsFootnote`).
extension MarkdownDocument {
    /// The kinds of the blocks the file reads a definition leaf of `kind` holding `content` as, where that's more than
    /// one: a footnote's running on past its first paragraph (`BlockWalker+Footnotes.swift`) that an edit left opening
    /// no note by cmark's labels (`^1]:`, `[^1 ]:`, `[^]:`, `[1]:`), whose blocks indented under it then read as code,
    /// and lazy lines after that code as paragraphs. A save expecting one block would read the file again, parting them
    /// for good, where finishing the edit makes the note one again. `nil` for a leaf the file reads as one block; for
    /// one still opening a note, whose text an edit parted (a blank line with too few spaces), and for one whose later
    /// blocks no note would hold (another note, a heading, a paragraph after a blank line, blocks in containers), or that
    /// the file reads defining other labels than the model does, or whose paragraphs it shows otherwise than as written:
    /// a save reads those again. (A link's definition with indented code typed after it can't be told from a note's with
    /// its `^` deleted: it's kept one leaf too.)
    static func blockKinds(ofDefinition kind: LeafKind, content: LeafContent, references: ReferenceTable) -> [LeafKind]? {
        guard case .raw(let reason) = kind, reason == .referenceDefinition || reason == .footnoteDefinition else {
            return nil
        }
        let text = content.asText
        // Lines end at a line feed or carriage return only, as Markdown's do: a label may hold a form feed.
        guard !FootnoteReader.opensDefinition(Array(text.utf8.prefix { $0 != 10 && $0 != 13 })[...]) else {
            return nil
        }
        // Its text as written, each line's indentation kept. Blocks a note runs on with come after a blank line.
        let source = SourceBuffer(text)
        guard (0..<source.lineCount).dropFirst().contains(where: { line in
            source.bytes[source.lineRange(line)].allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 }
        }) else {
            return nil
        }
        let blocks = MarkdownParser.parseBlocks(source)
        let leaves = Array(blocks.leaves)
        // Its first line, the opening an edit broke, reads as a paragraph or a definition (`[1]: A.`), not `# ^1]: A.`.
        guard leaves.count > 1, leaves[0].kind == .paragraph || leaves[0].kind.isDefinition,
              leaves.allSatisfy({ $0.containers.frames.isEmpty }) else {
            return nil
        }
        // The labels the leaf defines (`footnoteLabels(of:in:)`) are those the file then does: a note a lazy line of the
        // broken one opened (`lazy\n[^2]: c`) is a paragraph's text there. So are the links it defines, read as the model
        // reads a link's definition leaf, its lines' indentation off: a label a blank line parts (`[\n\n    q]: /u`)
        // defines nothing there.
        var defined = ReferenceTable()
        defined.addFootnotes(footnoteLabels(ofText: Array(text.utf8)[...], isFootnote: reason == .footnoteDefinition))
        if reason == .referenceDefinition {
            defined.add(CMarkReferences.leadingDefinitions(in: definitionText(of: text)[...]))
        }
        guard defined.footnotes == blocks.references.footnotes, defined.sources == blocks.references.sources else {
            return nil
        }
        func lines(of leaf: Leaf) -> ClosedRange<Int>? {
            guard case .source(let range) = leaf.body, !range.isEmpty else {
                return nil
            }
            return source.line(containing: range.lowerBound)...source.line(containing: range.upperBound - 1)
        }
        for (previous, leaf) in zip(leaves, leaves.dropFirst()) where leaf.kind != .code(.indented) {
            guard leaf.kind == .paragraph, previous.kind == .code(.indented), let code = lines(of: previous), let lazy = lines(of: leaf),
                  lazy.lowerBound == code.upperBound + 1 else {
                return nil
            }
        }
        // Its paragraphs show their text as written, as a broken note of one paragraph must (`paragraphText`): the
        // model keeps it all as source, so one the file shows otherwise (`&amp;`, a link `references` defines) is read
        // again.
        for leaf in leaves where leaf.kind == .paragraph {
            guard let text = LeafContentReader.extractedText(of: leaf, in: blocks),
                  showsTextAsWritten(InlineParser.parse(Array(text.utf8), references: references)) else {
                return nil
            }
        }
        return leaves.map(\.kind)
    }
}
