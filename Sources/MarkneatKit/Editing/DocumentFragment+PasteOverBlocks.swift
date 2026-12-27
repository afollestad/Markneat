import Foundation

/// Pasting over selected blocks.
extension MarkdownDocument {
    /// Pastes `fragment` over the selected blocks in `range`: they go, an empty paragraph in the first one's containers
    /// takes their place (after the table, when they were rows with more of it on both sides, which a paragraph between
    /// would cut in two), and the fragment fills it. What's left of an item whose first block went then follows the last
    /// pasted block, as after a join (`settleItems`): `x` over `b` in `- a\n- b\n  - c` writes `- a\n- x\n  - c`, and over
    /// both items `- x\n  - c`, rather than `- - c` under a marker with nothing of its own; Delete's settling
    /// (`deleteBlocks(_:)`) would hand it to the item before, or lift it. Returns the position after the pasted content.
    @discardableResult
    public mutating func paste(_ fragment: DocumentFragment, overBlocks range: Range<Int>) -> DocumentPosition {
        let containers = leaves[range.lowerBound].containers
        let ended = leaves[range.upperBound - 1].containers
        delete(range)
        var target = range.lowerBound
        if target > 0, let rows = tableRows(around: target), rows.contains(target - 1) {
            target = rows.upperBound
        }
        insert([(kind: .paragraph, content: .inline(.empty))], at: target, containers: containers)
        // In an item, first: the paste could join lists that blocks lifted after it then go between. Outside any, that would
        // lift what the pasted item is to take.
        if containers.frames.last?.listItem != nil {
            settleItems(of: ended, joinedInto: target)
        }
        let end = paste(fragment, at: DocumentPosition(index: target, offset: 0))
        settleItems(of: ended, joinedInto: end.index)
        return end
    }
}
