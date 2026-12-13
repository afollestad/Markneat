import AppKit
import MarkneatEditorCore
import SwiftUI

/// The front matter header on the canvas, over its block's slot.
final class FrontMatterHeaderHost: NSView, NSUserInterfaceValidations, FrontMatterHeaderHosting {
    private let controller: NSHostingController<FrontMatterHeader<FrontMatterTextField>>
    private let actions: FrontMatterHeaderActions
    /// Where its fields' typing is undone: the canvas it sits in would take it to the document's.
    private let fieldsUndo: () -> UndoManager?
    /// The document's undo, for a step its inputs have none of their own to undo before: a tag just entered, its pill
    /// still open for the next.
    private weak var canvas: BlockListCanvas?
    package private(set) var content = FrontMatterHeaderContent()

    init(actions: FrontMatterHeaderActions, canvas: BlockListCanvas, fieldsUndo: @escaping () -> UndoManager?) {
        self.actions = actions
        self.canvas = canvas
        self.fieldsUndo = fieldsUndo
        controller = NSHostingController(rootView: Self.header(FrontMatterHeaderContent(), actions: actions))
        // The list sizes the host from `height(fittingWidth:)`; left to size itself, it would fight the slot's frame.
        controller.sizingOptions = []
        super.init(frame: .zero)
        controller.view.autoresizingMask = [.width, .height]
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        true
    }

    override var undoManager: UndoManager? {
        fieldsUndo()
    }

    @objc func undo(_ sender: Any?) {
        if let undo = fieldsUndo(), undo.canUndo {
            undo.undo()
        } else if !holdsNewField {
            documentStep { $0.undo(sender) }
        }
    }

    /// Not the document's while the input holds typing of its own: its text would go for an older step, as a text view's
    /// typing ends what it could redo.
    @objc func redo(_ sender: Any?) {
        if let undo = fieldsUndo(), undo.canRedo {
            undo.redo()
        } else if fieldsUndo()?.canUndo != true, !holdsNewField {
            documentStep { $0.redo(sender) }
        }
    }

    /// Whether the keyboard is in the new field's row with something typed there: a document step would close the row,
    /// dropping it for a step it has nothing to do with.
    private var holdsNewField: Bool {
        editingField?.input?.isNewField == true && Self.fields(in: self).contains { $0.input?.isNewField == true && !$0.stringValue.isEmpty }
    }

    /// The input lets go first, holding nothing typed: left as the step puts its caret back, it would commit the text
    /// it holds over the field the step restored.
    private func documentStep(_ step: (BlockListCanvas) -> Void) {
        guard let canvas else {
            return
        }
        canvas.list?.engine.finishFrontMatterEditing(discarding: true)
        step(canvas)
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let undo = fieldsUndo()
        switch item.action {
        case #selector(undo(_:)) where undo?.canUndo == true:
            // Named here, or the menu keeps the name the document's last step gave it.
            (item as? NSMenuItem)?.title = undo?.undoMenuItemTitle ?? "Undo"
            return true
        case #selector(redo(_:)) where undo?.canRedo == true:
            (item as? NSMenuItem)?.title = undo?.redoMenuItemTitle ?? "Redo"
            return true
        case #selector(redo(_:)) where undo?.canUndo == true:
            (item as? NSMenuItem)?.title = "Redo"
            return false
        case #selector(undo(_:)) where holdsNewField:
            (item as? NSMenuItem)?.title = "Undo"
            return false
        case #selector(redo(_:)) where holdsNewField:
            (item as? NSMenuItem)?.title = "Redo"
            return false
        case #selector(undo(_:)), #selector(redo(_:)):
            return canvas?.validateUserInterfaceItem(item) ?? false
        default:
            return true
        }
    }

    /// Shows `content`, as a new root view rather than through observation: an observed change reaches the view only on
    /// a later turn of the run loop, after `height(fittingWidth:)` would have measured the content before it.
    @discardableResult
    package func show(_ content: FrontMatterHeaderContent) -> Bool {
        guard content != self.content else {
            return false
        }
        self.content = content
        controller.rootView = Self.header(content, actions: actions)
        return true
    }

    static func header(_ content: FrontMatterHeaderContent, actions: FrontMatterHeaderActions) -> FrontMatterHeader<FrontMatterTextField> {
        FrontMatterHeader(content: content, actions: actions) { field, onEditing in
            FrontMatterTextField(
                input: field.input,
                text: field.text,
                placeholder: field.placeholder,
                label: field.label,
                font: field.font,
                width: field.width,
                onKeyboard: actions.inputTookKeyboard,
                onChange: actions.inputChanged,
                onSelect: actions.inputSelected,
                onEnd: actions.inputEnded,
                onEditing: onEditing
            )
        }
    }

    /// How tall the header stands `width` points wide.
    package func height(fittingWidth width: CGFloat) -> CGFloat {
        controller.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    /// The field for `input`, laid out first (`FrontMatterHeaderHosting.text(of:)`).
    func field(for input: FrontMatterInput) -> FrontMatterInputField? {
        layoutSubtreeIfNeeded()
        return Self.fields(in: self).first { $0.input == input }
    }

    package func inputs() -> [FrontMatterInput] {
        Self.fields(in: self).compactMap(\.input).sorted { Self.order($0, of: content) < Self.order($1, of: content) }
    }

    var editingField: FrontMatterInputField? {
        (window?.firstResponder as? NSView).flatMap { responder in
            Self.fields(in: self).first { responder.isDescendant(of: $0) }
        }
    }

    package var hasKeyboard: Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
    }

    package var editingInput: FrontMatterInput? {
        editingField?.input
    }

    package var editingText: String? {
        editingField?.currentEditor()?.string
    }

    package func text(of input: FrontMatterInput) -> String? {
        field(for: input)?.stringValue
    }

    package func setText(_ text: String, of input: FrontMatterInput) {
        field(for: input)?.stringValue = text
    }

    package func giveKeyboard(to input: FrontMatterInput) -> Bool {
        guard let field = field(for: input) else {
            return false
        }
        window?.makeFirstResponder(field)
        return true
    }

    package func abortEditing() {
        _ = editingField?.abortEditing()
    }

    package func wrappedSize(of input: FrontMatterInput) -> CGSize? {
        Self.fields(in: self).first { $0.input == input }?.wrappedSize
    }

    package func followSelection(in input: FrontMatterInput) {
        guard let field = Self.fields(in: self).first(where: { $0.input == input }), let editor = field.currentEditor() as? NSTextView,
              let location = field.followedLocation, let caret = Self.caret(in: editor, at: location) else {
            return
        }
        layoutSubtreeIfNeeded()
        scrollToVisible(convert(caret, from: editor))
    }

    /// From the field editor's layout: `firstRect(forCharacterRange:actualRange:)` gives only what shows of it. Not
    /// through `layoutManager`, which would turn the window's shared TextKit 2 field editor into TextKit 1.
    private static func caret(in editor: NSTextView, at location: Int) -> NSRect? {
        guard let layout = editor.textLayoutManager, let content = layout.textContentManager,
              let place = content.location(content.documentRange.location, offsetBy: min(location, (editor.string as NSString).length)) else {
            return nil
        }
        var caret: NSRect?
        layout.enumerateTextSegments(in: NSTextRange(location: place), type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
            caret = frame
            return false
        }
        let origin = editor.textContainerOrigin
        return caret.map { $0.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0) }
    }

    private static func order(_ input: FrontMatterInput, of content: FrontMatterHeaderContent) -> Int {
        switch input {
        case .newTag:
            -1
        case .value(let id):
            content.rows.firstIndex { $0.id == id } ?? Int.max - 2
        case .newField:
            Int.max - 1
        case .newFieldValue:
            Int.max
        }
    }

    private static func fields(in view: NSView) -> [FrontMatterInputField] {
        (view as? FrontMatterInputField).map { [$0] } ?? view.subviews.flatMap(fields(in:))
    }
}
