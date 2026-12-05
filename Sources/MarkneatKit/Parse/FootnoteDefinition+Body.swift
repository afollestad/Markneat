import Foundation

/// What a footnote says, read as blocks: its first paragraph, and the blocks indented four columns under it that its
/// leaf holds (`BlockWalker+Footnotes.swift`).
extension FootnoteDefinition {
    /// The note's Markdown on its own: its first line's text after the opening, then each later line with the four
    /// columns of indentation that carry the note on taken off; a lazy line, indented less, as it is. Columns count from
    /// the leaf's text, which starts at its containers' content, so a tab ends on the fourth (in an item or a quote whose
    /// text doesn't start on a tab stop, cmark's columns are the line's, and a tab there can read otherwise).
    var text: String {
        var result = ""
        var lineStart = body.startIndex
        while lineStart < body.endIndex {
            let lineEnd = Self.lineEnd(in: body, from: lineStart)
            let line = body[lineStart..<lineEnd]
            result += lineStart == body.startIndex ? line : Self.dropIndent(line)
            lineStart = lineEnd
        }
        if let last = result.last, last == "\n" || last == "\r\n" || last == "\r" {
            result.removeLast()
        }
        return result
    }

    /// The note's blocks (`text`), parsed on their own against `references`, the host document's (each label of the
    /// note's own defined only where the host doesn't); `nil` where that reading and cmark-gfm's of the note itself
    /// (`CMarkFootnotes`) differ, as for a lazy line after an opening line with nothing after it, which a note never
    /// takes, or a definition nested in it, which only cmark reads (and moves out of it, to the document's end).
    func blocks(references: ReferenceTable) -> MarkdownDocument? {
        let text = text
        let written = body.base[opening.lowerBound..<body.endIndex]
        // Definitions the note's text opens, which cmark reads nested in it, and moves out once a reference names them.
        let nested = FootnoteReader.labels(in: Array(text.utf8)[...])
        guard CMarkFootnotes(Array(written.utf8)[...], labels: [Array(label.utf8)[...]] + nested).readsLikeDefinition(text) else {
            return nil
        }
        return blocksAsWritten(references: references)
    }

    /// The note's blocks (`text`) parsed on their own, whether or not cmark reads the note so (`blocks(references:)`):
    /// for following a note's links (`MarkdownReferences`), where the few notes cmark ends sooner still have theirs
    /// read, a link on a line after one that ends the note for cmark alone (a tag, a setext underline) at worst misread.
    func blocksAsWritten(references: ReferenceTable) -> MarkdownDocument {
        var document = MarkdownParser.parseBlocks(SourceBuffer(text))
        // The note's own link definitions, which cmark reads as the document's; but no footnotes: it holds none.
        var filled = references.filling(from: document.references)
        filled.takeFootnotes(from: references)
        document.references = filled
        return document
    }

    /// What a note of one paragraph says (`blocks(references:)`); `nil` for one of other blocks, or more than one.
    func content(references: ReferenceTable) -> InlineContent? {
        guard let blocks = blocks(references: references), blocks.leaves.count == 1, let leaf = blocks.leaves.first, leaf.kind == .paragraph,
              case .inline(let content) = LeafContentReader.content(of: leaf, in: blocks) else {
            return nil
        }
        return content
    }

    /// Past the line ending of the line starting at `start`: an LF, a CR LF (one `Character`), or a lone CR.
    private static func lineEnd(in text: Substring, from start: String.Index) -> String.Index {
        guard let end = text[start...].firstIndex(where: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) else {
            return text.endIndex
        }
        return text.index(after: end)
    }

    /// `line` without the four columns of indentation that carry a note on, or as it is when it has fewer.
    private static func dropIndent(_ line: Substring) -> Substring {
        var column = 0
        var index = line.startIndex
        while column < 4, index < line.endIndex, line[index] == " " || line[index] == "\t" {
            column += line[index] == "\t" ? 4 - column % 4 : 1
            index = line.index(after: index)
        }
        return column == 4 ? line[index...] : line
    }
}
