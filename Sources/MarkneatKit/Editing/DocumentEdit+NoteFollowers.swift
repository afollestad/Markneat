import Foundation

/// The block right under a note an edit changed, kept out of it: an edit leaving the note ending in paragraph text would
/// have the next read take in a block that wasn't the note's.
extension MarkdownDocument {
    /// The block right under the definition at `index`, an edit having changed it, written afresh from its lines where it
    /// would now read as more of it, with no line of its own between them: an item that can't interrupt a paragraph
    /// (`readsOtherwiseUnderText`) under a definition that would take it in (`BlockWalker.takesInItemAfter`: a lazy line
    /// typed after a note's code), or a block under a note that would take its lines in (`BlockWalker.takesIn(_:of:in:after:in:)`:
    /// the blank line before its code deleted, a definition typed after it), in the note's containers or outside its
    /// items (`leavesNoteAsText`). Each save then decides again whether it needs a blank line before it
    /// (`Writer.needsBlankLineBefore`), so a later edit leaving the note not taking it in drops it. As after an emptied
    /// paragraph, the block's first line is spelled anew (`02.` as `2.`, `---` as `***`), and stays so.
    mutating func separateFromDefinition(after index: Int) {
        let next = index + 1
        guard next < leaves.count, !separatorHoldsALine(at: next) else {
            return
        }
        let isItem = readsOtherwiseUnderText(next, after: index)
        let isOutside = !isItem && leavesNoteAsText(next, after: index)
        guard isItem || isOutside || continuesNoteAsText(next, after: index),
              case .text(let text) = LeafContentReader.content(of: leaves[index], in: self) else {
            return
        }
        // Asked of with its own lines: a divider or an HTML block that interrupts the note's paragraph stays as it is.
        let note = Array(text.utf8)[...]
        // A table right under it, whose header row is its last line as cmark reads them, is read with it.
        var lines = writtenLines(of: leaves[next])
        if let header = tableHeader(after: next) {
            lines = [header, header + 1].reduce(lines) { lines, row in lines.flatMap { lines in writtenLines(of: leaves[row]).map { lines + $0 } } }
        }
        var taken = isItem ? BlockWalker.takesInItemAfter(note)
            : BlockWalker.takesIn(lines, of: leaves[next].kind, in: leaves[next].containers, after: note, in: leaves[index].containers)
        // GitHub may read it as a lazy line of the note where the parse doesn't (outside the note's items; a definition, a
        // table, a heading's text or a paragraph with lazy lines, which the parse never folds into a note): separated
        // only where edits made it one, not where the file already read so.
        if !taken, !isItem, let first = lines?.first?.text {
            taken = Self.newlyContinues(first, after: note, as: leaves[index], in: self)
        }
        guard taken else {
            return
        }
        var leaf = leaves[next]
        leaf.body = Self.reprefixed(leaf.body, from: leaf.containers)
        leaves[next] = leaf
    }

    /// Whether cmark-gfm reads `line` right under `note` (the text of the note leaf `leaf` in `document`) as a lazy line of
    /// it, where it didn't under the note as the file wrote it (`EditedBody.writtenAt`; a note an edit put in place
    /// went on through nothing). The edit and the save both ask it, so a block GitHub already showed as the note's keeps
    /// its bytes.
    static func newlyContinues(_ line: [UInt8], after note: ArraySlice<UInt8>, as leaf: Leaf, in document: MarkdownDocument) -> Bool {
        let range: Range<Int>?
        let containers: ContainerPath?
        switch leaf.body {
        case .source:
            // Untouched, the note reads as the file wrote it.
            return false
        case let .moved(lines, prefixedFor):
            (range, containers) = (lines, prefixedFor)
        case .edited(let body):
            (range, containers) = (body.writtenAt, body.writtenIn)
        }
        guard BlockWalker.continuesLazily(line, after: note) else {
            return false
        }
        guard let range, let containers else {
            return true
        }
        var written = leaf
        (written.body, written.containers) = (.source(range), containers)
        guard case .text(let text) = LeafContentReader.content(of: written, in: document) else {
            return true
        }
        return !BlockWalker.continuesLazily(line, after: Array(text.utf8)[...])
    }

    /// The index of the header row of a table right under the leaf at `index` in its containers, its delimiter row next.
    private func tableHeader(after index: Int) -> Int? {
        let header = index + 1
        guard header + 1 < leaves.count, case .tableRow(let row) = leaves[header].kind, row.role == .header,
              leaves[header].containers == leaves[index].containers, !separatorHoldsALine(at: header) else {
            return nil
        }
        return header
    }

    /// The lines of `leaf` copied from the file, past the prefixes they were written with, its lazy ones as they were;
    /// `nil` for an edited one, which counts as taken (`BlockWalker.takesIn`).
    private func writtenLines(of leaf: Leaf) -> [Line]? {
        let range: Range<Int>
        let containers: ContainerPath
        switch leaf.body {
        case .source(let written):
            (range, containers) = (written, leaf.containers)
        case let .moved(written, prefixedFor):
            (range, containers) = (written, prefixedFor)
        case .edited:
            return nil
        }
        let extractor = ContentExtractor(source: source)
        var lines: [Line] = []
        var line = source.line(containing: range.lowerBound)
        while line < source.lineCount, source.lineStarts[line] < range.upperBound {
            let cursor = extractor.stripContainers(source.lineRange(line), containers: containers, isFirstLine: false)
            let rest = cursor.rest
            let text = Array(repeating: UInt8(ascii: " "), count: rest.padding) + source.bytes[rest.range]
            lines.append(Line(text: text, ending: [10], isLazy: cursor.isLazy && !lines.isEmpty))
            line += 1
        }
        return lines
    }

    /// Whether the leaf at `next` is a block a note at `index` right above it, in the same containers, would take in
    /// were it to end in a paragraph (`LeafKind.mayContinueNoteText`).
    private func continuesNoteAsText(_ next: Int, after index: Int) -> Bool {
        leaves[index].kind == .raw(.footnoteDefinition) && leaves[next].containers == leaves[index].containers
            && leaves[next].kind.mayContinueNoteText
    }

    /// Whether the leaf at `next` is a block outside the list items a note at `index` right above it is in (an item's
    /// later block ended them), which a lazy line of the note would reach were it to end in a paragraph
    /// (`LeafKind.mayContinueNoteText`).
    private func leavesNoteAsText(_ next: Int, after index: Int) -> Bool {
        let note = leaves[index].containers
        let containers = leaves[next].containers
        guard leaves[index].kind == .raw(.footnoteDefinition), containers.depth < note.depth,
              ContainerPrefixes.sharedDepth(note, containers) == containers.depth else {
            return false
        }
        return leaves[next].kind.mayContinueNoteText
    }
}
