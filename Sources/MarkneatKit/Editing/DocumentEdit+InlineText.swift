import Foundation

/// A leaf's run of inline text, which links, images, and typed Markdown go in: a paragraph's or heading's whole text, or
/// one cell of a table's header or body row.
public struct InlineText: Sendable, Hashable {
    public let content: InlineContent
    /// Where it starts among the leaf's offsets: a cell's, past the cells before it and their separators.
    public let start: Int
    /// The cell it is, in a table row.
    public let column: Int?

    /// `range` of the leaf's offsets, as an offset range in this text.
    public func local(_ range: Range<Int>) -> Range<Int> {
        (range.lowerBound - start)..<(range.upperBound - start)
    }

    /// `range` of this text, as an offset range of the leaf's.
    public func leaf(_ range: Range<Int>) -> Range<Int> {
        (range.lowerBound + start)..<(range.upperBound + start)
    }
}

extension MarkdownDocument {
    /// The inline text of the leaf at `index` that `range` lies in (a cell's end counting as its own, as
    /// `CellPosition` counts it; a paragraph's, whatever the range); `nil` where it lies in none: across a row's cells,
    /// or in a block of other text.
    public func inlineText(at index: Int, covering range: Range<Int>) -> InlineText? {
        guard leaves.indices.contains(index), range.lowerBound >= 0 else {
            return nil
        }
        switch content(at: index) {
        case .inline(let content):
            return InlineText(content: content, start: 0, column: nil)
        case .cells(let cells) where !cells.isEmpty:
            let column = CellPosition(range.lowerBound, in: cells).column
            let start = CellPosition.start(of: column, in: cells)
            guard range.lowerBound >= start, range.upperBound <= start + cells[column].length else {
                return nil
            }
            return InlineText(content: cells[column], start: start, column: column)
        default:
            return nil
        }
    }

    /// The inline text of the leaf at `index`: its whole (a paragraph's or heading's), or, `column`, that cell's in a
    /// table row.
    public func inlineText(at index: Int, column: Int?) -> InlineText? {
        guard leaves.indices.contains(index) else {
            return nil
        }
        switch (content(at: index), column) {
        case (.inline(let content), nil):
            return InlineText(content: content, start: 0, column: nil)
        case let (.cells(cells), column?) where cells.indices.contains(column):
            return InlineText(content: cells[column], start: CellPosition.start(of: column, in: cells), column: column)
        default:
            return nil
        }
    }

    /// Puts `content` in place of `text`, inline text of the leaf at `index`.
    public mutating func replaceInlineText(_ text: InlineText, at index: Int, with content: InlineContent) {
        guard let column = text.column else {
            replaceContent(at: index, with: .inline(content))
            return
        }
        guard case .cells(var cells) = self.content(at: index), cells.indices.contains(column) else {
            return
        }
        cells[column] = content
        replaceContent(at: index, with: .cells(cells))
    }
}
