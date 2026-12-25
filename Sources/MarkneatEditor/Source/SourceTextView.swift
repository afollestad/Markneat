import AppKit
import MarkneatEditorCore

/// Source mode's text view: plain text, no substitutions, and its own undo history, which a load clears.
final class SourceTextView: NSTextView, SourceTextHosting {
    weak var controller: SourceEditorController? {
        didSet {
            if controller !== oldValue {
                takeIgnoredWords()
            }
        }
    }
    var highlighter: SourceHighlighter?
    var imageDirectory: URL?
    private let history = UndoManager()
    /// Whether an input method's composition was open as last told (`SourceEditorController.onComposingChange`).
    private var reportedComposing = false
    /// Whether the composition began over text (a selection, text an input method reconverts), which leaves the view as
    /// it begins: emptied, it takes that text with it.
    private var compositionReplacesText = false
    /// The word under the context menu as it opened, and whether it was learned then (`SourceTextView+Spelling.swift`).
    var wordInMenu: (word: String, learned: Bool)?
    /// Counts what overtakes a check of what's shown: another such check, a word ignored, or checking turned on or off
    /// (`recheckShownSpelling()`).
    var spellingGeneration = 0
    /// Check Document Now's search, and the spelling panel (`SourceTextView+CheckDocument.swift`).
    let documentCheck = DocumentSpellingCheck()
    var isVoiceOverOn: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }

    /// A point more on each side, as a block redraws (`TextBlockView`): scrolling can leave lines between whole points.
    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(rect.isEmpty ? rect : rect.insetBy(dx: -1, dy: -1), avoidAdditionalLayout: flag)
    }

    override func viewWillDraw() {
        highlighter?.highlightIfNeeded()
        super.viewWillDraw()
    }

    override var undoManager: UndoManager? {
        history
    }

    /// Edit ▸ Undo and Redo stop here: past the view, the window answers them from its own manager, which holds the
    /// sidebar's file steps and never this view's. A composition lands first, as in `BlockListEngine.undo()`.
    @objc func undo(_ sender: Any?) {
        guard isEditable else {
            return
        }
        commitComposition()
        history.undo()
    }

    @objc func redo(_ sender: Any?) {
        guard isEditable else {
            return
        }
        history.redo()
    }

    /// Whether Edit ▸ Undo or Redo can run, titled for the step it would take; `nil` for any other item.
    func validateUndo(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        switch item.action {
        case #selector(undo(_:)):
            (item as? NSMenuItem)?.title = history.undoMenuItemTitle
            return isEditable && history.canUndo
        case #selector(redo(_:)):
            (item as? NSMenuItem)?.title = history.redoMenuItemTitle
            return isEditable && history.canRedo
        default:
            return nil
        }
    }

    #if DEBUG
    override var shouldDrawInsertionPoint: Bool {
        !LocalEventMonitors.isLocked && super.shouldDrawInsertionPoint
    }
    #endif

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followSpellingNotices()
        if window != nil {
            controller?.textViewMovedToWindow()
        } else {
            // It would go on reading a text no one sees, which its highlighter and storage outlive the view to give it.
            documentCheck.cancel()
        }
    }

    /// A composition is committed as the keyboard leaves (the sidebar, a field): AppKit leaves it marked, where no key
    /// reaches it again, and the app holds autosave and reloads while one is open (`onComposingChange`) until the next
    /// flush. Unmarking first is safe while nothing makes `super` refuse: the delegate implements no
    /// `textShouldEndEditing(_:)`.
    override func resignFirstResponder() -> Bool {
        commitComposition()
        return super.resignFirstResponder()
    }

    func commitComposition() {
        guard hasMarkedText() else {
            return
        }
        unmarkText()
        // The input method lets go of it too, or it would send it again with the next key.
        inputContext?.discardMarkedText()
    }

    /// AppKit reports no change for marked text, as a composition begins, changes, or is emptied, though an emptied one
    /// over a selection has taken the selected text out: that's reported here, and the composition's start and end are.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText() {
            let replaced = replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange
            compositionReplacesText = replaced.length > 0
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if !hasMarkedText() {
            if compositionReplacesText {
                controller?.onTextChange?()
            }
            compositionReplacesText = false
        }
        compositionDidChange()
    }

    /// A composition ends here as the input method commits it, or as an edit command takes its text out (Delete, Cut, a
    /// change of case). `unmarkText()` ends it in `setMarkedText`, emptying it before it inserts the text.
    override func didChangeText() {
        super.didChangeText()
        compositionDidChange()
    }

    /// Tells the controller when a composition opens or closes, however it does (committed, emptied, deleted).
    private func compositionDidChange() {
        let composing = hasMarkedText()
        guard composing != reportedComposing else {
            return
        }
        reportedComposing = composing
        controller?.onComposingChange?(composing)
    }

    func replaceAll(with text: String) {
        // A composition goes with the text it was in (Use Theirs over it), unreported as a change, and the input method
        // lets go of it too, or it would send it again with the next key.
        if hasMarkedText() {
            compositionReplacesText = false
            setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            inputContext?.discardMarkedText()
        }
        history.removeAllActions()
        string = text
        highlighter?.seed(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        scrollRangeToVisible(NSRange(location: 0, length: 0))
        history.removeAllActions()
    }

    func scrollBack(to range: NSRange) {
        scrollRangeToVisible(range)
    }

    /// Lays out only what's shown, but that much it must: with non-contiguous layout, asking without layout finds only
    /// what happened to be laid out already, as little as the first line of a file just loaded.
    func shownCharacters() -> NSRange? {
        guard let layoutManager, let textContainer, !visibleRect.isEmpty else {
            return nil
        }
        let rect = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        return layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(forBoundingRect: rect, in: textContainer), actualGlyphRange: nil)
    }

    /// Escape would open the completion list; Markdown has nothing to complete.
    override func complete(_ sender: Any?) {}

    override func toggleContinuousSpellChecking(_ sender: Any?) {
        spellingGeneration += 1
        super.toggleContinuousSpellChecking(sender)
        controller?.onSpellingChange?(isContinuousSpellCheckingEnabled)
    }

    override func toggleGrammarChecking(_ sender: Any?) {
        spellingGeneration += 1
        super.toggleGrammarChecking(sender)
        controller?.onGrammarChange?(isGrammarCheckingEnabled)
    }

    // MARK: SourceTextHosting

    var sourceStorage: NSTextStorage? {
        textStorage
    }

    var sourceSelection: NSRange {
        selectedRange()
    }

    func selectSource(_ range: NSRange) {
        setSelectedRange(range)
    }

    var isComposing: Bool {
        hasMarkedText()
    }

    var isInWindow: Bool {
        window != nil
    }

    var sourceTextWidth: CGFloat {
        textContainer.map { max($0.size.width - 2 * $0.lineFragmentPadding, 0) } ?? 0
    }

    var hasKeyboard: Bool {
        window?.firstResponder === self
    }

    var keyboardIsFree: Bool {
        window?.firstResponder == nil || window?.firstResponder === window
    }

    func takeKeyboard() {
        window?.makeFirstResponder(self)
    }

    func resignKeyboard() {
        window?.makeFirstResponder(nil)
    }

    func colorsChanged() {
        needsDisplay = true
    }

    func unmarkSpelling(in range: NSRange) {
        layoutManager?.removeTemporaryAttribute(.spellingState, forCharacterRange: range)
    }
}

extension SourceEditorController {
    /// The Mac's source view on screen.
    var textView: SourceTextView? {
        get { host as? SourceTextView }
        set { host = newValue }
    }
}
