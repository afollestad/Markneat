import Foundation

/// How a block's text lines up with the same block's text holding more: what a save writes reads back without the
/// blanks Markdown can't hold at a line's ends (`MarkdownSerializer`), which the text it was written from keeps, as does
/// a view showing that; a view also shows a composition its model doesn't hold yet.
///
/// Each unit of the shorter text is matched to the first equal one of the longer after the one before it, a line
/// break (and a table's cell boundary) only to another: a dropped space sits beside a break, never is one, and taking the
/// break for it would put a place on the other side of the line break. A composition's text can match the text after
/// it, which puts places in it off by its length until it's committed (find commits it first).
public struct LeafTextDrift: Sendable {
    /// Where the units the shorter text lacks are in the longer, in increasing order.
    private let dropped: [Int]
    private let moreLength: Int

    /// `nil` unless `fewer`'s text is `more`'s with units left out, which are all blanks (spaces, tabs, and line
    /// breaks) when `onlyBlanks`: what a save drops, where any other difference is an edit, which says nothing of where
    /// a place in one text is in the other. `fewerLength` takes `fewer`'s text as that long, cut or padded with spaces,
    /// as `DocumentText` counts a leaf the parser measured otherwise (a defined footnote's reference): offsets in it count
    /// to its summary's length.
    public init?(fewer: LeafContent, fewerLength: Int? = nil, more: LeafContent, onlyBlanks: Bool = false) {
        var units = Self.marked(fewer)
        if let fewerLength {
            if units.count > fewerLength {
                units.removeLast(units.count - fewerLength)
            } else {
                units += repeatElement(0x20, count: fewerLength - units.count)
            }
        }
        self.init(fewer: units, more: Self.marked(more), onlyBlanks: onlyBlanks)
    }

    private init?(fewer: [UInt32], more: [UInt32], onlyBlanks: Bool) {
        guard fewer.count < more.count else {
            return nil
        }
        var dropped: [Int] = []
        var matched = 0
        for (place, unit) in more.enumerated() {
            if matched < fewer.count, unit == fewer[matched] {
                matched += 1
            } else if onlyBlanks, !Self.isBlank(unit) {
                return nil
            } else {
                dropped.append(place)
            }
        }
        guard matched == fewer.count else {
            return nil
        }
        self.dropped = dropped
        moreLength = more.count
    }

    private var fewerLength: Int {
        moreLength - dropped.count
    }

    /// How many of the shorter text's units come before `offset` in the longer.
    public func fewerOffset(ofMore offset: Int) -> Int {
        var low = 0
        var high = dropped.count
        while low < high {
            let middle = (low + high) / 2
            if dropped[middle] < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return min(max(offset, 0), moreLength) - low
    }

    /// `offset`, in the shorter text, in the longer: where the unit after it is, or for a range's end
    /// (`endingRange`), just past the unit before it, so a range takes in nothing the longer holds beyond its ends.
    public func moreOffset(ofFewer offset: Int, endingRange: Bool = false) -> Int {
        let offset = min(max(offset, 0), fewerLength)
        if endingRange {
            return offset == 0 ? 0 : place(ofUnit: offset - 1) + 1
        }
        return offset == fewerLength ? moreLength : place(ofUnit: offset)
    }

    /// Where the shorter text's unit `unit` is in the longer: each unit dropped at or before it moves it along one.
    private func place(ofUnit unit: Int) -> Int {
        var place = unit
        for drop in dropped {
            guard drop <= place else {
                break
            }
            place += 1
        }
        return place
    }

    /// Stands for a soft break, a hard break, and a cell boundary in `marked(_:)`'s units: no UTF-16 unit equals one, so
    /// a space or a typed line separator never matches a break, nor a tab a cell's end.
    private static let softBreak: UInt32 = 0x1_0000
    private static let hardBreak: UInt32 = 0x1_0001
    private static let cellBoundary: UInt32 = 0x1_0002

    private static func isBlank(_ unit: UInt32) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == softBreak || unit == hardBreak
    }

    /// `content`'s text (`PlainTextProjection`) as units, its breaks and cell boundaries marked.
    private static func marked(_ content: LeafContent) -> [UInt32] {
        switch content {
        case .inline(let inline):
            return marked(inline)
        case .cells(let cells):
            var units: [UInt32] = []
            for (index, cell) in cells.enumerated() {
                if index > 0 {
                    units.append(cellBoundary)
                }
                units += marked(cell)
            }
            return units
        case .text(let text):
            return text.utf16.map(UInt32.init)
        case .none:
            return []
        }
    }

    private static func marked(_ inline: InlineContent) -> [UInt32] {
        var units = inline.text.utf16.map(UInt32.init)
        for span in inline.spans where span.range.lowerBound >= 0 && span.range.upperBound <= units.count {
            switch span.style {
            case .softBreak:
                span.range.forEach { units[$0] = softBreak }
            case .hardBreak:
                span.range.forEach { units[$0] = hardBreak }
            default:
                continue
            }
        }
        return units
    }
}

extension MarkdownDocument {
    /// The longest text (UTF-16 units) a place is carried through (`position(of:in:endingRange:)`), which reads both
    /// blocks' text: a reload or ⌘/ shouldn't stall on a paragraph of megabytes, which the editor shows in segments of
    /// plain text anyway.
    static let carriesWithin = 256 * 1024

    /// `position`, a place in `other`, as the same place in this document: in the leaf with the same identity, at the
    /// same text, past blanks one of the two holds and the other doesn't (`LeafTextDrift`). A save, and text written
    /// out afresh (source mode's, a workspace search's), read back without blanks the document they were written from
    /// keeps, so the two share blocks whose offsets differ. A range's end (`endingRange`) takes in none of the blanks
    /// past the text before it. Unchanged where this document has no such leaf; at the same offset in it where the texts
    /// differ otherwise (an edit or a reload landed between them), or either is longer than `carriesWithin`.
    public func position(of position: DocumentPosition, in other: MarkdownDocument, endingRange: Bool = false) -> DocumentPosition {
        guard position.index >= 0, position.index < other.leaves.count else {
            return position
        }
        let leaf = other.leaves[position.index]
        let index: Int? = position.index < leaves.count && leaves[position.index].id == leaf.id
            ? position.index
            : DocumentOutline.leaf(of: leaf.id, near: position.index, in: self)
        guard let index else {
            return position
        }
        let placed = DocumentPosition(index: index, offset: position.offset)
        let length = leaves[index].summary.displayLength
        // Most often the same text, which a summary tells without reading it.
        guard length != leaf.summary.displayLength, max(length, leaf.summary.displayLength) <= Self.carriesWithin else {
            return placed
        }
        let content = content(at: index)
        let otherContent = other.content(at: position.index)
        if length < leaf.summary.displayLength, let drift = LeafTextDrift(fewer: content, more: otherContent, onlyBlanks: true) {
            return DocumentPosition(index: index, offset: drift.fewerOffset(ofMore: position.offset))
        }
        if length > leaf.summary.displayLength, let drift = LeafTextDrift(fewer: otherContent, more: content, onlyBlanks: true) {
            return DocumentPosition(index: index, offset: drift.moreOffset(ofFewer: position.offset, endingRange: endingRange))
        }
        return placed
    }
}
