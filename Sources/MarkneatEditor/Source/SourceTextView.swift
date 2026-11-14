import AppKit

/// Source mode's text view: plain text, no substitutions, and its own undo history, which a load clears.
final class SourceTextView: NSTextView {
    weak var controller: SourceEditorController?
    var highlighter: SourceHighlighter?
    private let history = UndoManager()

    override func viewWillDraw() {
        highlighter?.highlightIfNeeded()
        super.viewWillDraw()
    }

    override var undoManager: UndoManager? {
        history
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            controller?.textViewMovedToWindow()
        }
    }

    /// A composition is committed as the keyboard leaves (the sidebar, a field): AppKit leaves it marked, where no key
    /// reaches it again, and the app's commit of the text would wait on it (`SourceEditorController.isComposing`),
    /// holding autosave until the next flush.
    override func resignFirstResponder() -> Bool {
        if hasMarkedText() {
            unmarkText()
            // The input method lets go of it too, or it would send it again with the next key.
            inputContext?.discardMarkedText()
        }
        return super.resignFirstResponder()
    }

    func replaceAll(with text: String) {
        history.removeAllActions()
        string = text
        highlighter?.seed(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        scrollRangeToVisible(NSRange(location: 0, length: 0))
        history.removeAllActions()
    }

    /// Escape would open the completion list; Markdown has nothing to complete.
    override func complete(_ sender: Any?) {}

    override func toggleContinuousSpellChecking(_ sender: Any?) {
        super.toggleContinuousSpellChecking(sender)
        controller?.onSpellingChange?(isContinuousSpellCheckingEnabled)
    }

    override func toggleGrammarChecking(_ sender: Any?) {
        super.toggleGrammarChecking(sender)
        controller?.onGrammarChange?(isGrammarCheckingEnabled)
    }
}
