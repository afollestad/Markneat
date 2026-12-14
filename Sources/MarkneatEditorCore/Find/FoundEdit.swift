import MarkneatKit

/// A replacement find makes: in the text of block `leaf`, `range` replaced with `string`.
struct FoundEdit {
    let leaf: Int
    let range: Range<Int>
    let string: String
}

/// Find's edits, each in its block, none overlapping, the last first.
extension [FoundEdit] {
    /// Where `position` is once these edits are made: past the text each one before it put in, or right after what
    /// replaced the text it was inside.
    func position(_ position: DocumentPosition) -> DocumentPosition {
        var shift = 0
        // In the block's order: they go last first.
        for edit in reversed() where edit.leaf == position.index && edit.range.lowerBound < position.offset {
            let length = edit.string.utf16.count
            guard position.offset >= edit.range.upperBound else {
                return DocumentPosition(index: position.index, offset: edit.range.lowerBound + shift + length)
            }
            shift += length - edit.range.count
        }
        return DocumentPosition(index: position.index, offset: position.offset + shift)
    }

    /// `position`, a place in `old`'s text with only these edits made (`position(_:)`), carried into `new` at the same
    /// text where its block also reads otherwise for definitions they changed (a marker gone back to its text):
    /// `MarkdownDocument.position(of:relinkedFrom:)`. Unchanged where the block reads alike. Reads the block's text in
    /// both for each place carried, so only for a command whose edits changed definitions (`ChangedLabels`), never a
    /// keystroke.
    func carry(_ position: DocumentPosition, from old: MarkdownDocument, to new: MarkdownDocument) -> DocumentPosition {
        let index = position.index
        guard index >= 0, index < old.leaves.count, index < new.leaves.count else {
            return position
        }
        let before = [UInt16](PlainTextProjection.text(of: old.content(at: index)).utf16)
        var units: [UInt16] = []
        units.reserveCapacity(before.count)
        var cursor = 0
        // In the block's order: they go last first.
        for edit in reversed() where edit.leaf == index && edit.range.lowerBound >= cursor && edit.range.upperBound <= before.count {
            units.append(contentsOf: before[cursor..<edit.range.lowerBound])
            units.append(contentsOf: edit.string.utf16)
            cursor = edit.range.upperBound
        }
        units.append(contentsOf: before[cursor...])
        return new.position(of: position, relinkedFrom: units)
    }
}
