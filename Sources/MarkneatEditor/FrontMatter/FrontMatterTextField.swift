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
}

/// How an input's editing ended: by Return, Tab, Shift-Tab or Esc, or by the keyboard going elsewhere.
enum FrontMatterInputEnd {
    case returned
    case tabbed
    case backtabbed
    case escaped
    case left
}

/// A single-line input in the header, an AppKit field so the list can give it the keyboard (`makeFirstResponder`) and
/// take Return, Tab and Esc from it before SwiftUI's key equivalents would (`Sources/MarkneatEditor/AGENTS.md`).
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
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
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
        let height = field.intrinsicContentSize.height
        // No wider than offered: a flow's row is narrower than a long tag.
        let fixed = width.map { min($0, proposal.width ?? $0) }
        return CGSize(width: fixed ?? proposal.width ?? field.intrinsicContentSize.width, height: height)
    }

    private func update(_ field: FrontMatterInputField, coordinator: Coordinator) {
        coordinator.parent = self
        field.input = input
        field.onKeyboard = onKeyboard
        field.onChange = onChange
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

        func controlTextDidEndEditing(_ notification: Notification) {
            guard !ending, let field = notification.object as? NSTextField else {
                return
            }
            parent.onEnd(parent.input, field.stringValue, .left)
        }
    }
}

/// The header's input field: says which input it is, when it takes the keyboard, whether it edits, and what it holds as
/// that changes.
final class FrontMatterInputField: NSTextField {
    var input: FrontMatterInput?
    var onKeyboard: (() -> Void)?
    var onChange: ((FrontMatterInput, String) -> Void)?
    var onEditing: ((Bool) -> Void)?
    /// The field editor's text, followed while this field edits: undo and an input method's marked text change it without
    /// `controlTextDidChange`.
    private var editing: NSTextStorage?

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

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took {
            follow((currentEditor() as? NSTextView)?.textStorage)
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

    private func follow(_ storage: NSTextStorage?) {
        if let editing {
            NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: editing)
        }
        editing = storage
        if let storage {
            NotificationCenter.default.addObserver(
                self, selector: #selector(editingDidChange), name: NSTextStorage.didProcessEditingNotification, object: storage
            )
        }
    }

    @objc private func editingDidChange(_ notification: Notification) {
        guard let input, let storage = editing, storage.editedMask.contains(.editedCharacters) else {
            return
        }
        onChange?(input, storage.string)
    }
}
