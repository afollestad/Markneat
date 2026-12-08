import AppKit
import MarkneatKit
import SwiftUI

/// One of the header's inputs: a field's value, the new tag's, or the new field's name and value.
enum FrontMatterInput: Hashable {
    case value(FrontMatterFields.FieldID)
    case newTag
    case newField
    case newFieldValue

    var isNewField: Bool {
        self == .newField || self == .newFieldValue
    }

    /// Also takes line breaks.
    var wraps: Bool {
        switch self {
        case .value, .newFieldValue:
            true
        case .newTag, .newField:
            false
        }
    }
}

/// How an input's editing ended: by Return, Tab, Shift-Tab or Esc, or by the keyboard going elsewhere.
enum FrontMatterInputEnd {
    case returned
    case tabbed
    case backtabbed
    case escaped
    case left
}

/// An input in the header, an AppKit field so the list can give it the keyboard (`makeFirstResponder`) and take Return,
/// Tab and Esc from it before SwiftUI's key equivalents would (`Sources/MarkneatEditor/AGENTS.md`).
struct FrontMatterTextField: NSViewRepresentable {
    let input: FrontMatterInput
    let text: String
    let placeholder: String
    let label: String
    let font: NSFont
    /// A fixed width, else as wide as it's offered.
    var width: CGFloat?
    let onKeyboard: () -> Void
    let onChange: (FrontMatterInput, String) -> Void
    let onSelect: () -> Void
    let onEnd: (FrontMatterInput, String, FrontMatterInputEnd) -> Void
    var onEditing: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FrontMatterInputField {
        let field = FrontMatterInputField()
        field.isBordered = false
        field.drawsBackground = false
        // The header draws its own box (`FrontMatterInputBox`).
        field.focusRingType = .none
        field.usesSingleLineMode = !input.wraps
        field.lineBreakMode = input.wraps ? .byWordWrapping : .byTruncatingTail
        field.cell?.isScrollable = !input.wraps
        field.cell?.wraps = input.wraps
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        update(field, coordinator: context.coordinator)
        return field
    }

    func updateNSView(_ field: FrontMatterInputField, context: Context) {
        update(field, coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: FrontMatterInputField, context: Context) -> CGSize? {
        // No wider than offered: a flow's row is narrower than a long tag.
        let fixed = width.map { min($0, proposal.width ?? $0) }
        // A wrapping field has no intrinsic width.
        let width = fixed ?? proposal.width ?? max(field.intrinsicContentSize.width, 0)
        let height = input.wraps ? field.fittingHeight(width: width) : field.intrinsicContentSize.height
        return CGSize(width: width, height: height)
    }

    private func update(_ field: FrontMatterInputField, coordinator: Coordinator) {
        coordinator.parent = self
        field.input = input
        field.onKeyboard = onKeyboard
        field.onChange = onChange
        field.onSelect = onSelect
        field.onEditing = onEditing
        if field.font != font {
            field.font = font
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
        }
        field.setAccessibilityLabel(label)
        // What's typed stays until it ends: this field's value may be the one being changed. A new tag's or field's inputs
        // hold only what's typed, which their commit reads after a redraw (`addNewField`, `commitLeft`).
        if case .value = input, field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FrontMatterTextField
        /// Set while a key ends the editing: the keyboard it moves ends it again, as leaving.
        private var ending = false

        init(_ parent: FrontMatterTextField) {
            self.parent = parent
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let end: FrontMatterInputEnd
            switch selector {
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)):
                breakLine(in: textView)
                return true
            case #selector(NSResponder.insertNewline(_:)) where parent.input.wraps && (control as? FrontMatterInputField)?.isShiftKey == true:
                breakLine(in: textView)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                end = .returned
            case #selector(NSResponder.insertTab(_:)):
                end = .tabbed
            case #selector(NSResponder.insertBacktab(_:)):
                end = .backtabbed
            case #selector(NSResponder.cancelOperation(_:)):
                end = .escaped
            default:
                return false
            }
            ending = true
            defer { ending = false }
            parent.onEnd(parent.input, textView.string, end)
            return true
        }

        /// A line break in a value, as `\n` whichever key typed it: `insertLineBreak:` would type U+2028.
        private func breakLine(in textView: NSTextView) {
            if parent.input.wraps {
                textView.insertNewlineIgnoringFieldEditor(nil)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard !ending, let field = notification.object as? NSTextField else {
                return
            }
            parent.onEnd(parent.input, field.stringValue, .left)
        }
    }
}

/// The header's input field: says which input it is, when it takes the keyboard, whether it edits, and when its text or
/// selection changes.
final class FrontMatterInputField: NSTextField {
    var input: FrontMatterInput?
    var onKeyboard: (() -> Void)?
    var onChange: ((FrontMatterInput, String) -> Void)?
    var onSelect: (() -> Void)?
    var onEditing: ((Bool) -> Void)?
    /// Tests stand in for `NSApp.currentEvent`, which only an event the app received sets.
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }

    var isShiftKey: Bool {
        currentEvent()?.modifierFlags.contains(.shift) == true
    }

    /// The field editor while this field edits, followed: undo and an input method's marked text change its text without
    /// `controlTextDidChange`, and the field's delegate is never told its selection changed (`NSTextField` implements
    /// `textViewDidChangeSelection:` itself).
    private var editor: NSTextView?

    /// Where the document keeps the field editor's selection in view; nil holds the view still. Not seeded on a press:
    /// the field editor places its caret without telling until the press ends, and a follow queued now would scroll the
    /// text under it.
    private(set) var followedLocation: Int?

    /// The header's (`FrontMatterHeaderHost`), not the hosting view's own, which SwiftUI keeps for its views.
    override var undoManager: UndoManager? {
        var view = superview
        while let current = view, !(current is FrontMatterHeaderHost) {
            view = current.superview
        }
        return view?.undoManager
    }

    /// What the field editor undoes in while it edits this field: AppKit asks the field, not its `undoManager`.
    @objc(undoManagerForTextView:)
    func undoManager(for view: NSTextView) -> UndoManager? {
        undoManager
    }

    /// How tall the field stands `width` points wide holding what it shows: while it edits, the field editor's text,
    /// which its cell holds only once the editing ends.
    func fittingHeight(width: CGFloat) -> CGFloat {
        guard let cell = cell?.copy() as? NSCell else {
            return intrinsicContentSize.height
        }
        if let editor = currentEditor() {
            cell.stringValue = editor.string
        }
        return cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    var wrappedSize: CGSize {
        CGSize(width: bounds.width, height: fittingHeight(width: bounds.width))
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took {
            follow(currentEditor() as? NSTextView)
            onEditing?(true)
            onKeyboard?()
        }
        return took
    }

    // The inputs share one undo manager, where the field editor's steps outlive its editing: undone in another input,
    // they'd replay this one's ranges over that one's text.
    override func textDidEndEditing(_ notification: Notification) {
        follow(nil)
        onEditing?(false)
        super.textDidEndEditing(notification)
        undoManager?.removeAllActions()
    }

    override func abortEditing() -> Bool {
        follow(nil)
        onEditing?(false)
        let aborted = super.abortEditing()
        undoManager?.removeAllActions()
        return aborted
    }

    private func follow(_ editor: NSTextView?) {
        if let followed = self.editor {
            NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: followed.textStorage)
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: followed)
        }
        self.editor = editor
        let pressed = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(currentEvent()?.type)
        followedLocation = pressed ? nil : editor?.selectedRange().location
        if let editor, let storage = editor.textStorage {
            NotificationCenter.default.addObserver(
                self, selector: #selector(editingDidChange), name: NSTextStorage.didProcessEditingNotification, object: storage
            )
            NotificationCenter.default.addObserver(
                self, selector: #selector(selectionDidChange), name: NSTextView.didChangeSelectionNotification, object: editor
            )
        }
    }

    @objc private func selectionDidChange(_ notification: Notification) {
        guard let editor else {
            return
        }
        let new = editor.selectedRange()
        let old = (notification.userInfo?["NSOldSelectedCharacterRange"] as? NSValue)?.rangeValue
        if new.length > 0, new.length == (editor.string as NSString).length {
            followedLocation = nil
        } else if old == new {
            // AppKit also tells when nothing moved, as on a second click: what was followed still is.
        } else if new.length == 0 {
            followedLocation = new.location
        } else if old?.location == new.location {
            followedLocation = new.upperBound
        } else if old?.upperBound == new.upperBound {
            followedLocation = new.location
        } else {
            followedLocation = nil
        }
        onSelect?()
    }

    @objc private func editingDidChange(_ notification: Notification) {
        guard let input, let storage = editor?.textStorage, storage.editedMask.contains(.editedCharacters) else {
            return
        }
        onChange?(input, storage.string)
    }
}
