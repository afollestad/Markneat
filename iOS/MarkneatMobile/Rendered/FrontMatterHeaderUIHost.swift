import MarkneatEditorCore
import SwiftUI
import UIKit

/// The front matter header on the canvas, over its block's slot.
final class FrontMatterHeaderUIHost: UIView, FrontMatterHeaderHosting {
    private let controller: UIHostingController<FrontMatterHeader<FrontMatterTextField>>
    private let actions: FrontMatterHeaderActions
    private(set) var content = FrontMatterHeaderContent()
    /// The width last measured at and the header's height there, before the slot rounds it up.
    private var fitted: (width: CGFloat, height: CGFloat)?

    init(actions: FrontMatterHeaderActions) {
        self.actions = actions
        controller = UIHostingController(rootView: Self.header(FrontMatterHeaderContent(), actions: actions))
        // The list sizes the host from `height(fittingWidth:)`; left to size itself, it would fight the slot's frame.
        controller.sizingOptions = []
        controller.view.backgroundColor = .clear
        super.init(frame: .zero)
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    private static func header(_ content: FrontMatterHeaderContent, actions: FrontMatterHeaderActions) -> FrontMatterHeader<FrontMatterTextField> {
        FrontMatterHeader(content: content, actions: actions) { field, onEditing in
            FrontMatterTextField(spec: field, actions: actions, onEditing: onEditing)
        }
    }

    /// Shows `content`, as a new root view rather than through observation: an observed change reaches the view only on
    /// a later turn of the run loop, after `height(fittingWidth:)` would have measured the content before it.
    @discardableResult
    func show(_ content: FrontMatterHeaderContent) -> Bool {
        guard content != self.content else {
            return false
        }
        self.content = content
        controller.rootView = Self.header(content, actions: actions)
        return true
    }

    func height(fittingWidth width: CGFloat) -> CGFloat {
        let height = controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        fitted = (width, height)
        setNeedsLayout()
        return height.rounded(.up)
    }

    /// Lays the header out at its own height from the top: filling the slot, SwiftUI centers it in the rounding's slack,
    /// which differs with the content, so the fields above an opening row would move.
    override func layoutSubviews() {
        super.layoutSubviews()
        let height = fitted.flatMap { abs($0.width - bounds.width) <= 0.25 ? $0.height : nil } ?? bounds.height
        controller.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: height)
    }

    func inputs() -> [FrontMatterInput] {
        content.tabOrder(fields().map(\.events.input))
    }

    var hasKeyboard: Bool {
        editingField != nil
    }

    var editingInput: FrontMatterInput? {
        editingField?.events.input
    }

    var editingText: String? {
        editingField?.typed
    }

    func text(of input: FrontMatterInput) -> String? {
        field(for: input)?.typed
    }

    /// Told as a change while the input edits, as the Mac's field editor tells it: the new tag's pill fits what it holds.
    func setText(_ text: String, of input: FrontMatterInput) {
        guard let field = field(for: input) else {
            return
        }
        // Landed first, or the keyboard would go on composing over the text set.
        if let field = field as? UITextInput, field.markedTextRange != nil {
            field.unmarkText()
        }
        field.typed = text
        // Its typing's steps would replay over the new text, which UIKit doesn't clear them for: one throws, out of range.
        field.undoManager?.removeAllActions()
        if field.isFirstResponder {
            field.events.changed(text)
        }
    }

    func giveKeyboard(to input: FrontMatterInput) -> Bool {
        guard let field = field(for: input) else {
            return false
        }
        _ = field.becomeFirstResponder()
        return true
    }

    func abortEditing() {
        guard let field = editingField else {
            return
        }
        field.events.quietly {
            _ = field.resignFirstResponder()
        }
    }

    func wrappedSize(of input: FrontMatterInput) -> CGSize? {
        fields().first { $0.events.input == input }.map { field in
            CGSize(width: field.bounds.width, height: field.sizeThatFits(CGSize(width: field.bounds.width, height: .greatestFiniteMagnitude)).height)
        }
    }

    func followSelection(in input: FrontMatterInput) {
        guard let field = fields().first(where: { $0.events.input == input }) as? FrontMatterValueView, field.isFirstResponder,
              let list = canvas?.list else {
            return
        }
        layoutIfNeeded()
        guard let caret = field.caretRect else {
            return
        }
        list.scrollRectToVisible(field.convert(caret, to: list), animated: false)
    }

    /// Whether an input's Undo, or Redo, would do anything: as the Mac's `FrontMatterHeaderHost.undo(_:)` and `redo(_:)`
    /// decide, for the same reasons. An input's typing is in its own undo manager, which UIKit's fields and text views
    /// keep whatever `undoManager` says.
    func canStep(redo: Bool) -> Bool {
        let typing = editingField?.undoManager
        if redo ? typing?.canRedo == true : typing?.canUndo == true {
            return true
        }
        guard !holdsNewField, !(redo && typing?.canUndo == true), let history = canvas?.undoManager else {
            return false
        }
        return redo ? history.canRedo : history.canUndo
    }

    /// Undoes, or redoes, an input's typing, else the document's step once the input lets go.
    func step(redo: Bool) {
        let step = { (undo: UndoManager?) in
            if redo {
                undo?.redo()
            } else {
                undo?.undo()
            }
        }
        let typing = editingField?.undoManager
        if redo ? typing?.canRedo == true : typing?.canUndo == true {
            step(typing)
        } else if canStep(redo: redo), let canvas {
            canvas.list?.engine.finishFrontMatterEditing(discarding: true)
            step(canvas.undoManager)
        }
    }

    static func header(of view: UIView) -> FrontMatterHeaderUIHost? {
        sequence(first: view, next: \.superview).lazy.compactMap { $0 as? FrontMatterHeaderUIHost }.first
    }

    private var canvas: BlockListCanvasUIView? {
        superview as? BlockListCanvasUIView
    }

    /// `FrontMatterHeaderHost.holdsNewField`.
    private var holdsNewField: Bool {
        editingInput?.isNewField == true && fields().contains { $0.events.input.isNewField && !$0.typed.isEmpty }
    }

    var editingField: (any FrontMatterInputView)? {
        fields().first { $0.isFirstResponder }
    }

    /// The input for `input`, laid out first: a new row's shows only then. Asked from one of the header's own buttons,
    /// SwiftUI holds the new root view back until its hosting view is next laid out, which nothing has asked of yet.
    func field(for input: FrontMatterInput) -> (any FrontMatterInputView)? {
        controller.view.setNeedsLayout()
        layoutIfNeeded()
        return fields().first { $0.events.input == input }
    }

    private func fields(in view: UIView? = nil) -> [any FrontMatterInputView] {
        let view = view ?? self
        return (view as? any FrontMatterInputView).map { [$0] } ?? view.subviews.flatMap { fields(in: $0) }
    }
}
