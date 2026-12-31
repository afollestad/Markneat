import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// Source mode's text view: plain text, no substitutions, and its own undo history (UIKit gives each text view one, apart
/// from the window's), which a load clears. TextKit 1 with non-contiguous layout, so only what's shown is laid out,
/// whatever the file's size.
final class SourceTextView: UITextView, SourceTextHosting, NSTextStorageDelegate, EditorCommandTarget {
    weak var controller: SourceEditorController?
    private(set) var highlighter: SourceHighlighter?
    var imageDirectory: URL?
    /// Whether an input method's composition was open as last told (`SourceEditorController.onComposingChange`).
    private var reportedComposing = false
    /// Whether the composition began over text, which leaves the view as it begins.
    private var compositionReplacesText = false
    /// Whether marked text or a load is changing the text, which reports its own changes (`setMarkedText`).
    private var isChangingMarkedText = false
    var keyboardBar: UIView? {
        didSet { keyboardInset?.follow(keyboardBar) }
    }
    private var keyboardInset: KeyboardInset?
    private var shownHeight: CGFloat = 0
    /// Where `scrollBack(to:)` goes once the view has a size, which SwiftUI gives it after it joins the window.
    private var startWaitingForSize: Int?

    /// `isEditable` as SwiftUI's update sets it. With the keyboard here that changes it, which waits until after the update
    /// for `BlockListUIView.editabilityDidChange()`'s reason.
    var takesEdits = true {
        didSet {
            guard takesEdits != oldValue else {
                return
            }
            if isFirstResponder {
                Task { isEditable = takesEdits }
            } else {
                isEditable = takesEdits
            }
        }
    }

    init(theme: SourceTheme) {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        keyboardInset = KeyboardInset(self)
        isFindInteractionEnabled = true
        autocorrectionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        // Predictions and math results show as marked text, which would pass for a composition (`isComposing`).
        inlinePredictionType = .no
        mathExpressionCompletionType = .no
        let inset = EditorMetrics.sourceTextInset
        textContainerInset = UIEdgeInsets(top: inset.height, left: inset.width, bottom: inset.height, right: inset.width)
        backgroundColor = .systemBackground
        textColor = theme.textColor
        accessibilityLabel = "Markdown source"
        highlighter = SourceHighlighter(host: self, theme: theme)
        storage.delegate = self
        KeyboardBar.follow(sizeClassOf: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    /// Called as edits are processed, on the main thread: UIKit edits a text view's storage there.
    nonisolated func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorage.EditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        let length = textStorage.length
        MainActor.assumeIsolated {
            highlighter?.storageEdited(editedMask, range: editedRange, changeInLength: delta, length: length)
            // Typing lays out only the lines it touched, which `layoutSubviews` colors.
            if editedMask.contains(.editedCharacters) {
                setNeedsLayout()
            }
        }
    }

    /// Colors what's about to show first: a scroll lays the view out at each step.
    override func layoutSubviews() {
        highlighter?.highlightIfNeeded()
        super.layoutSubviews()
        keyboardInset?.update()
        if let start = startWaitingForSize, window != nil, !bounds.isEmpty {
            startWaitingForSize = nil
            showAtTop(start)
        }
        let height = bounds.inset(by: adjustedContentInset).height
        // UIKit scrolls the caret into view as the keyboard comes, before `keyboardInset` grows. Animated: a plain offset
        // loses to the scroll UIKit has under way. The rest as the rendered view's (`BlockListUIView.layoutSubviews`).
        if height < shownHeight, !isTracking, window?.isKeyWindow == true, isFirstResponder, let end = selectedTextRange?.end {
            scrollRectToVisible(caretRect(for: end), animated: true)
        }
        shownHeight = height
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            controller?.textViewMovedToWindow()
        }
    }

    /// A composition is committed as the keyboard leaves, as on the Mac (`SourceEditorController.host`).
    override func resignFirstResponder() -> Bool {
        commitComposition()
        if isFirstResponder {
            controller?.keyboardLeft(self)
        }
        return super.resignFirstResponder()
    }

    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        changeMarkedText { super.setMarkedText(markedText, selectedRange: selectedRange) }
    }

    override func setAttributedMarkedText(_ markedText: NSAttributedString?, selectedRange: NSRange) {
        changeMarkedText { super.setAttributedMarkedText(markedText, selectedRange: selectedRange) }
    }

    /// UIKit reports each change to marked text as an edit, an emptied composition's too: like the Mac, that's a change
    /// only once it took out the text it began over (a selection).
    private func changeMarkedText(_ change: () -> Void) {
        let wasComposing = isComposing
        if !wasComposing {
            compositionReplacesText = selectedRange.length > 0
        }
        isChangingMarkedText = true
        change()
        isChangingMarkedText = false
        if wasComposing, !isComposing, compositionReplacesText {
            controller?.onTextChange?()
        }
        compositionDidChange()
    }

    override func unmarkText() {
        super.unmarkText()
        compositionDidChange()
    }

    /// The delegate's `textViewDidChange(_:)`, which UIKit sends for marked text too: that's no change until it lands.
    func textDidChange() {
        compositionDidChange()
        if !isComposing, !isChangingMarkedText {
            controller?.onTextChange?()
        }
    }

    private func compositionDidChange() {
        let composing = isComposing
        guard composing != reportedComposing else {
            return
        }
        reportedComposing = composing
        controller?.onComposingChange?(composing)
    }

    // MARK: Keys

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + Self.formatKeys
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard action == #selector(runEditorCommand(_:)) else {
            return super.canPerformAction(action, withSender: sender)
        }
        return MenuCommand.of(sender)?.formatCommand.map(canRun) ?? false
    }

    func runEditorCommand(_ sender: UICommand) {
        if let command = MenuCommand.of(sender)?.formatCommand {
            run(command)
        }
    }

    private static let formatKeys = MenuCommand.keyCommands { $0.formatCommand != nil }

    // MARK: Keyboard bar

    override var inputAccessoryView: UIView? {
        // None over a read-only note, which the view still takes the keyboard for, to select in.
        get { isEditable ? KeyboardBar.shown(by: self, keyboardBar) : nil }
        set { keyboardBar = newValue }
    }

    // MARK: SourceTextHosting

    var string: String {
        textStorage.string
    }

    var sourceStorage: NSTextStorage? {
        textStorage
    }

    var sourceSelection: NSRange {
        selectedRange
    }

    func selectSource(_ range: NSRange) {
        startWaitingForSize = nil
        selectedRange = range
    }

    func replaceAll(with text: String) {
        // A composition goes with the text it was in (Use Theirs over it), unreported as a change.
        if isComposing {
            isChangingMarkedText = true
            unmarkText()
            isChangingMarkedText = false
        }
        startWaitingForSize = nil
        self.text = text
        highlighter?.seed(text)
        selectedRange = NSRange(location: 0, length: 0)
        // Not `scrollRangeToVisible`: SwiftUI loads the text before sizing the view, where that scrolls the first lines
        // away for good. Laid out first, or the old offset comes back as the new text's layout catches up.
        layoutIfNeeded()
        contentOffset = CGPoint(x: -adjustedContentInset.left, y: -adjustedContentInset.top)
        undoManager?.removeAllActions()
    }

    /// Through `UITextInput`, which records each replacement in the view's undo and reports it to the delegate; grouped,
    /// the command is one step. Not while the keyboard types elsewhere, or is away: UIKit makes quotes and dashes smart
    /// then, whatever `smartQuotesType` says, which breaks the Markdown an image or a sketch goes in as.
    func replace(_ changes: [SourceEdit.Change], named name: String) -> Bool {
        // Not `isFirstResponder`, which stays true as another window takes the keyboard.
        let hasKeyboard = inputDelegate != nil
        undoManager?.beginUndoGrouping()
        // From the end, so each range is still where the text before the edit had it.
        for change in changes.reversed() {
            guard hasKeyboard else {
                let end = change.range.lowerBound + change.text.utf16.count
                write(change.text, over: NSRange(change.range), selecting: NSRange(location: end, length: 0), undoneTo: selectedRange)
                continue
            }
            guard let start = position(from: beginningOfDocument, offset: change.range.lowerBound),
                  let end = position(from: start, offset: change.range.count),
                  let range = textRange(from: start, to: end) else {
                continue
            }
            replace(range, withText: change.text)
        }
        undoManager?.endUndoGrouping()
        undoManager?.setActionName(name)
        return true
    }

    /// Writes `text` over `range` and selects `selection`; undoing it selects `earlier`. Reports it as UIKit does its own
    /// edits: to the keyboard, which may be back as it's undone, and to an open find bar, which searches again.
    private func write(_ text: String, over range: NSRange, selecting selection: NSRange, undoneTo earlier: NSRange) {
        let replaced = textStorage.attributedSubstring(from: range).string
        undoManager?.registerUndo(withTarget: self) { view in
            let written = NSRange(location: range.location, length: text.utf16.count)
            view.write(replaced, over: written, selecting: earlier, undoneTo: selection)
        }
        inputDelegate?.textWillChange(self)
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        selectedRange = selection
        inputDelegate?.textDidChange(self)
        delegate?.textViewDidChange?(self)
        NotificationCenter.default.post(name: UITextView.textDidChangeNotification, object: self)
    }

    /// iOS has no alert sound for a command that can't act.
    func beep() {}

    var isComposing: Bool {
        markedTextRange != nil
    }

    func commitComposition() {
        if isComposing {
            unmarkText()
        }
    }

    var isInWindow: Bool {
        window != nil
    }

    var sourceTextWidth: CGFloat {
        max(textContainer.size.width - 2 * textContainer.lineFragmentPadding, 0)
    }

    var hasKeyboard: Bool {
        isFirstResponder
    }

    var keyboard: EditorKeyboard? {
        if isFirstResponder {
            return .text
        }
        return findInteraction?.isFindNavigatorVisible == true ? .findBar : nil
    }

    var keyboardIsFree: Bool {
        window?.keyboardIsFree ?? true
    }

    /// Closing hands the keyboard back with no editing notice over a read-only note.
    override func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        super.findInteraction(interaction, didEnd: session)
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: self)
    }

    func takeKeyboard() {
        becomeFirstResponder()
    }

    func resignKeyboard() {
        _ = resignFirstResponder()
    }

    /// UIKit's spelling takes no list of words to ignore.
    func takeIgnoredWords() {}

    /// Not `scrollRangeToVisible`, which leaves a text just loaded at its top.
    func scrollBack(to range: NSRange) {
        startWaitingForSize = range.location
        setNeedsLayout()
        if window != nil, !bounds.isEmpty {
            layoutIfNeeded()
        }
    }

    private func showAtTop(_ location: Int) {
        // Laid out from the start, or the lines above, only estimated, move it as they are.
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(location + 1, textStorage.length)))
        guard location < textStorage.length else {
            return
        }
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: location), effectiveRange: nil)
        // Rounded up: UIKit rounds to pixels, and just short of the line it would show the one above.
        let offset = (line.minY + textContainerInset.top).rounded(.up)
        // A scroll lays out the text there, and UIKit puts the old offset back when that changes the content's size.
        for _ in 0..<4 where abs(contentOffset.y - offset) > 1 {
            contentOffset.y = offset
        }
    }

    func shownCharacters() -> NSRange? {
        guard !bounds.isEmpty else {
            return nil
        }
        let rect = bounds.offsetBy(dx: -textContainerInset.left, dy: -textContainerInset.top)
        let glyphs = layoutManager.glyphRange(forBoundingRect: rect, in: textContainer)
        return layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    func colorsChanged() {
        setNeedsLayout()
    }

    /// UIKit's spelling marks can't be taken off a range.
    func unmarkSpelling(in range: NSRange) {}
}
