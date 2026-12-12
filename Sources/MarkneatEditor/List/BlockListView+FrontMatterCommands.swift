import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Insert ▸ Tags and Front Matter, and `/tags` and `/frontmatter`: the header opens its new tag's or new field's input,
/// above the first block while the document has no front matter yet, which the input's first commit makes.
extension BlockListView {
    /// Whether `command` would open an input in the header: front matter shown as its YAML takes the caret instead, for a
    /// field, and takes no tag.
    func canBeginFrontMatter(_ command: InsertCommand) -> Bool {
        guard isEditable, let first = engine.document?.leaves.first else {
            return false
        }
        return first.kind != .frontMatter || command == .frontMatter || engine.rendersConcealed(first)
    }

    func beginFrontMatter(_ command: InsertCommand) {
        commitMarkedText()
        guard canBeginFrontMatter(command), let document = engine.document, let first = document.leaves.first else {
            NSSound.beep()
            return
        }
        if first.kind == .frontMatter, !engine.rendersConcealed(first) {
            placeCaretAtFrontMatterEnd()
            return
        }
        // Before the YAML the caret may be in hides, taking it.
        if !frontMatterHeaderHasKeyboard, let caret = engine.caretPosition() {
            frontMatterHeaderSession().returnTo = FrontMatterReturnPlace(
                caret: caret, block: document.leaves[caret.index].id, length: engine.length(ofLeaf: caret.index)
            )
        }
        if engine.revealedBlock == first.id {
            engine.concealSource(unlessShowing: nil)
        }
        let input: FrontMatterInput = command == .tags ? .newTag : .newField
        beginAdding(input, scrolling: true)
    }

    /// Stands the header in item 0's gap while it shows with no front matter yet, and takes the gap back after. Every
    /// tile sets it, as an edit to item 0 or a new estimate gives the item its own gap again.
    package func syncPendingFrontMatterGap(_ geometry: ColumnGeometry) {
        guard let header = frontMatterHeader, let document = engine.document, engine.index.count > 0 else {
            return
        }
        guard header.isPending(in: document) else {
            if header.pendingGap != nil {
                header.pendingGap = nil
                // The document's first block has none above it (`BlockEstimator.appendItems`).
                engine.index.setGap(item: 0, to: 0)
            }
            return
        }
        let height = Double(frontMatterHeaderHeight(width: geometry.width))
        let below = Double(EditorMetrics.gap(after: .other, before: BlockEstimator.spacingKind(of: document.leaves[0])))
        let gap = height / Double(theme.pointsPerEm) + below
        header.pendingGap = gap
        if abs(engine.index.gap(ofItem: 0) / Double(theme.pointsPerEm) - gap) > 0.0001 {
            engine.index.setGap(item: 0, to: gap)
        }
    }

    /// Where the keyboard goes back to as it leaves the header: the caret a command opened it from, if its block's still
    /// there, one further on once the input made the front matter.
    func frontMatterReturnPosition() -> DocumentPosition? {
        guard let back = frontMatterHeader?.returnTo, let document = engine.document else {
            return nil
        }
        frontMatterHeader?.returnTo = nil
        let place = back.caret.index
        guard let leafIndex = [place, place + 1].first(where: { $0 < document.leaves.count && document.leaves[$0].id == back.block }) else {
            return nil
        }
        // The YAML it came from, changed since by the header, has the caret at its end, the offset naming another place.
        if leafIndex == 0, engine.length(ofLeaf: 0) != back.length, let end = frontMatterEnd() {
            return end
        }
        return DocumentPosition(index: leafIndex, offset: min(back.caret.offset, engine.length(ofLeaf: leafIndex)))
    }
}
