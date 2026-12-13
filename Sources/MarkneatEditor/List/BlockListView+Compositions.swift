import AppKit
import MarkneatKit

/// Input methods' compositions across the blocks: committed before anything acts on the document, and reported to the
/// app, which holds reloads and saves for them (`TypingBlock+Compositions.swift`).
extension BlockListView {
    /// Commits an input method's composition in the block that has one, as before undo, a theme change, or a mode
    /// switch: marked text never reaches the model, so it would be lost. A reload drops it instead (`setDocument`).
    public func commitMarkedText() {
        for block in engine.mounted.values where block.view.hasMarkedText() {
            block.view.textBlock.unmarkText()
            // The input method lets go of the composition too, or it would send it again with the next key.
            block.view.textBlock.inputContext?.discardMarkedText()
        }
        // And what one emptied left, not yet read back.
        for block in engine.mounted.values where block.view.awaitsReadBack {
            block.view.textBlock.readBackEmptiedComposition()
        }
    }
}
