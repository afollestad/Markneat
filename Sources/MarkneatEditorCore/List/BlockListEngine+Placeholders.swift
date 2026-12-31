import MarkneatKit

/// The empty paragraph the caret gets at the document's end where no block there takes it: in an empty document, and
/// after code, a table, a divider, or an image (a click below it, ↓ or ⌘Return out of it, `leaveBlock(at:)`).
extension BlockListEngine {
    /// Gives an empty document a paragraph, so the caret has a block to go to: no undo step, which would leave the
    /// document no block for the caret, and nothing in the file until it's typed in.
    package func ensureABlock() {
        guard let document, document.leaves.isEmpty else {
            return
        }
        commitEdit(touching: 0, changesFile: false) { $0.insert([(kind: .paragraph, content: .inline(.empty))], at: 0, containers: .root) }
    }

    /// Makes an empty paragraph at the end of the document, after a last block the caret can't type at the end of: in
    /// that block's containers (`inLastBlock`), or at the root. The file holds nothing of it until something's typed there
    /// (`MarkdownSerializer` writes none of the blocks that write nothing at a file's end), so making it doesn't mark the
    /// file edited, nor does undoing or redoing it; it's an undo step (`name`) all the same, so every step's document
    /// ends as the one after it does, and putting one back shows afresh only the leaves it changed. Returns its index.
    ///
    /// The containers are read in the document the edit is made to, not this view's: after a save, which renumbers lists
    /// (an item's text column moving), the view's still has them as they were.
    @discardableResult
    package func addPlaceholder(inLastBlock: Bool, named name: String) -> Int? {
        guard let document else {
            return nil
        }
        let index = document.leaves.count
        let made = commitStructural(touching: index, named: name, changesFile: false) { document in
            let containers = inLastBlock && index > 0 ? document.leaves[index - 1].containers : .root
            document.insert([(kind: .paragraph, content: .inline(.empty))], at: index, containers: containers)
        }
        return made ? index : nil
    }

    /// A click below the last block: the caret goes to its end, or, after a block that doesn't take typing at its end
    /// (code, a table, a divider, an image), to a paragraph made there (`addPlaceholder(inLastBlock:named:)`).
    package func clickedBelowLastBlock() {
        caretMovedByHand()
        ensureABlock()
        guard let document, let last = document.leaves.last else {
            return
        }
        let lastIndex = document.leaves.count - 1
        // An image alone in its paragraph shows as a block of its own, which typing after would join.
        let isImageBlock = if case .inline(let content) = document.content(at: lastIndex) { content.isLoneImage } else { false }
        if Self.isInline(last.kind), !isImageBlock {
            placeCaret(at: DocumentPosition(index: lastIndex, offset: Int.max))
            return
        }
        if let added = addPlaceholder(inLastBlock: false, named: "Typing") {
            placeCaret(at: DocumentPosition(index: added, offset: 0))
        }
    }
}
