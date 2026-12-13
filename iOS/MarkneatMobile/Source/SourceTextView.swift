import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// Source mode's text view: plain text, no substitutions, and its own undo history (UIKit gives each text view one, apart
/// from the window's), which a load clears. TextKit 1 with non-contiguous layout, so only what's shown is laid out,
/// whatever the file's size.
final class SourceTextView: UITextView, SourceTextHosting, NSTextStorageDelegate {
    weak var controller: SourceEditorController?
    private(set) var highlighter: SourceHighlighter?
    var imageDirectory: URL?
    var imageImport: Task<Bool, Never>?
    /// Whether an input method's composition was open as last told (`SourceEditorController.onComposingChange`).
    private var reportedComposing = false
    /// Whether the composition began over text, which leaves the view as it begins.
    private var compositionReplacesText = false
    /// Whether marked text or a load is changing the text, which reports its own changes (`setMarkedText`).
    private var isChangingMarkedText = false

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
        guard action == #selector(runFormatKey(_:)) else {
            return super.canPerformAction(action, withSender: sender)
        }
        return Self.formatCommand(of: sender).map(canRun) ?? false
    }

    @objc private func runFormatKey(_ sender: UIKeyCommand) {
        if let command = Self.formatCommand(of: sender) {
            run(command)
        }
    }

    private static func formatCommand(of sender: Any?) -> FormatCommand? {
        ((sender as? UIKeyCommand)?.propertyList as? Int).map { MenuCommand.allCases[$0] }?.formatCommand
    }

    /// The menu bar's shortcuts for the Format and Insert commands, ahead of UIKit's own (⌘B, ⌘I, ⌘U).
    private static let formatKeys: [UIKeyCommand] = MenuCommand.allCases.enumerated().compactMap { index, command in
        guard command.formatCommand != nil, let shortcut = command.shortcut else {
            return nil
        }
        let key = UIKeyCommand(
            title: command.title,
            action: #selector(runFormatKey(_:)),
            input: shortcut.input,
            modifierFlags: shortcut.modifierFlags,
            propertyList: index
        )
        key.wantsPriorityOverSystemBehavior = true
        return key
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
        selectedRange = range
    }

    func replaceAll(with text: String) {
        // A composition goes with the text it was in (Use Theirs over it), unreported as a change.
        if isComposing {
            isChangingMarkedText = true
            unmarkText()
            isChangingMarkedText = false
        }
        self.text = text
        highlighter?.seed(text)
        selectedRange = NSRange(location: 0, length: 0)
        scrollRangeToVisible(selectedRange)
        undoManager?.removeAllActions()
    }

    /// Through `UITextInput`, which records each replacement in the view's undo and reports it to the delegate; grouped,
    /// the command is one step.
    func replace(_ changes: [SourceEdit.Change], named name: String) -> Bool {
        undoManager?.beginUndoGrouping()
        // From the end, so each range is still where the text before the edit had it.
        for change in changes.reversed() {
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

    func takeKeyboard() {
        becomeFirstResponder()
    }

    func resignKeyboard() {
        _ = resignFirstResponder()
    }

    /// UIKit's spelling takes no list of words to ignore.
    func takeIgnoredWords() {}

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

extension MenuShortcut {
    var input: String {
        switch key {
        case KeyEquivalent.upArrow.character: UIKeyCommand.inputUpArrow
        case KeyEquivalent.downArrow.character: UIKeyCommand.inputDownArrow
        default: String(key)
        }
    }

    var modifierFlags: UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.command) {
            flags.insert(.command)
        }
        if modifiers.contains(.shift) {
            flags.insert(.shift)
        }
        if modifiers.contains(.option) {
            flags.insert(.alternate)
        }
        if modifiers.contains(.control) {
            flags.insert(.control)
        }
        return flags
    }
}
