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

    func replaceAll(with text: String) {
        history.removeAllActions()
        string = text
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
