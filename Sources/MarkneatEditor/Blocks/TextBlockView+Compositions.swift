import AppKit
import MarkneatEditorCore
import MarkneatKit

/// AppKit's input method compositions in a block, through the rules every platform's block shares
/// (`TypingBlock+Compositions.swift`).
extension TextBlockView {
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard let list else {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            return
        }
        list.reportingSelectionChange(.edit, composing: true) {
            mark(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
    }

    private func mark(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let replacementRange = beginComposition(replacing: replacementRange)
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        compositionMarked()
    }

    /// A composition is committed as the keyboard leaves (a click in another block, the canvas): AppKit leaves it marked
    /// in a text view that loses the keyboard to another, where no key reaches it again, so it would never land in the
    /// document, and the app would hold autosave and reloads for it (`compositionDidChange`) until the next flush.
    override func resignFirstResponder() -> Bool {
        if hasMarkedText() {
            unmarkText()
            // The input method lets go of it too, or it would send it again with the next key.
            inputContext?.discardMarkedText()
        }
        readBackEmptiedComposition()
        guard super.resignFirstResponder() else {
            return false
        }
        // The word at the caret, which AppKit left unmarked as being typed.
        list?.checkSpelling(of: self, leaving: true)
        return true
    }

    /// AppKit unmarks by clearing the marked text, then inserting it as typed. In between, nothing is composing and
    /// nothing's typed yet; reported then, the composition's end would let a reload the app was holding back for it
    /// replace the document before the text lands in it. So it's reported once, after.
    override func unmarkText() {
        isUnmarking = true
        super.unmarkText()
        isUnmarking = false
        list?.engine.compositionDidChange(in: self)
    }
}
