import AppKit
import MarkneatKit

/// Input methods' compositions across the blocks: committed before anything acts on the document, and reported to the
/// app, which holds reloads and saves for them (`TextBlockView+Compositions.swift`).
extension BlockListView {
    /// Commits an input method's composition in the block that has one, as before undo, a theme change, or a mode
    /// switch: marked text never reaches the model, so it would be lost. A reload drops it instead (`setDocument`).
    public func commitMarkedText() {
        for block in mounted.values where block.view.hasMarkedText() {
            block.view.unmarkText()
            // The input method lets go of the composition too, or it would send it again with the next key.
            block.view.inputContext?.discardMarkedText()
        }
        // And what one emptied left, not yet read back.
        for block in mounted.values where block.view.awaitsReadBack {
            block.view.readBackEmptiedComposition()
        }
    }

    /// Whether an input method is composing in any block, or one just emptied left a change not yet read back
    /// (`TextBlockView.awaitsReadBack`): either way the view holds text the document doesn't.
    var isComposing: Bool {
        mounted.values.contains { $0.view.hasMarkedText() || $0.view.awaitsReadBack }
    }

    /// Tells the app whether an input method is composing in any block, which keeps a reload from taking the
    /// composition (one block's ending, or typing elsewhere, says nothing of another's), and fits `view`'s block to its
    /// text: a composition isn't committed, so `apply` doesn't measure it, as it grows or as it's cancelled.
    func compositionDidChange(in view: TextBlockView) {
        controller?.onComposingChange?(isComposing)
        // A composition is typing, which takes away a card a click showed (`apply`): left showing, it would go as the
        // composition lands, which a click into the card's field does too, leaving the keyboard nowhere.
        if view.hasMarkedText() {
            closeClickedLinkCard()
        }
        guard let item = item(of: view), let block = mounted[item] else {
            return
        }
        let widthBefore = view.contentWidth
        let measured = view.layOut(width: block.width)
        // Code doesn't wrap: a composition past its edge widens it instead.
        if abs(measured.height - block.height) > 0.25 || (view.host != nil && view.contentWidth != widthBefore) {
            index.setMeasured(item: item, blockHeight: Double(measured.height), firstLine: Double(measured.firstLine))
            mounted[item]?.height = measured.height
            tileBlocks()
        }
    }
}
