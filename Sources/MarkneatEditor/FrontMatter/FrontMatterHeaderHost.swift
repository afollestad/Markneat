import AppKit
import SwiftUI

/// The front matter header on the canvas, over its block's slot.
final class FrontMatterHeaderHost: NSView, NSUserInterfaceValidations {
    private let controller: NSHostingController<FrontMatterHeader>
    private let actions: FrontMatterHeaderActions
    /// Where its fields' typing is undone: the canvas it sits in would take it to the document's.
    private let fieldsUndo: () -> UndoManager?
    private(set) var content = FrontMatterHeaderContent()

    init(actions: FrontMatterHeaderActions, fieldsUndo: @escaping () -> UndoManager?) {
        self.actions = actions
        self.fieldsUndo = fieldsUndo
        controller = NSHostingController(rootView: FrontMatterHeader(content: FrontMatterHeaderContent(), actions: actions))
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
        fieldsUndo()?.undo()
    }

    @objc func redo(_ sender: Any?) {
        fieldsUndo()?.redo()
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let undo = fieldsUndo()
        switch item.action {
        case #selector(undo(_:)):
            // Named here, or the menu keeps the name the document's last step gave it.
            (item as? NSMenuItem)?.title = undo?.undoMenuItemTitle ?? "Undo"
            return undo?.canUndo ?? false
        case #selector(redo(_:)):
            (item as? NSMenuItem)?.title = undo?.redoMenuItemTitle ?? "Redo"
            return undo?.canRedo ?? false
        default:
            return true
        }
    }

    /// Shows `content`, as a new root view rather than through observation: an observed change reaches the view only on
    /// a later turn of the run loop, after `height(fittingWidth:)` would have measured the content before it. Returns
    /// whether it changed.
    @discardableResult
    func show(_ content: FrontMatterHeaderContent) -> Bool {
        guard content != self.content else {
            return false
        }
        self.content = content
        controller.rootView = FrontMatterHeader(content: content, actions: actions)
        return true
    }

    /// How tall the header stands `width` points wide.
    func height(fittingWidth width: CGFloat) -> CGFloat {
        controller.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    /// The field for `input`, laid out first, as a new row's appears only then.
    func field(for input: FrontMatterInput) -> FrontMatterInputField? {
        layoutSubtreeIfNeeded()
        return Self.fields(in: self).first { $0.input == input }
    }

    /// The inputs in the order Tab goes through them.
    func inputs() -> [FrontMatterInput] {
        Self.fields(in: self).compactMap(\.input).sorted { Self.order($0, of: content) < Self.order($1, of: content) }
    }

    var editingField: FrontMatterInputField? {
        (window?.firstResponder as? NSView).flatMap { responder in
            Self.fields(in: self).first { responder.isDescendant(of: $0) }
        }
    }

    private static func order(_ input: FrontMatterInput, of content: FrontMatterHeaderContent) -> Int {
        switch input {
        case .newTag:
            -1
        case .value(let id):
            content.rows.firstIndex { $0.id == id } ?? Int.max - 1
        case .newField:
            Int.max
        }
    }

    private static func fields(in view: NSView) -> [FrontMatterInputField] {
        (view as? FrontMatterInputField).map { [$0] } ?? view.subviews.flatMap(fields(in:))
    }
}
