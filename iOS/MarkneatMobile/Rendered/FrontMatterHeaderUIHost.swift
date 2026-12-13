import MarkneatEditorCore
import SwiftUI
import UIKit

/// The front matter header on the canvas, over its block's slot. The read-only list shows its fields' values, so it has
/// no inputs to give the keyboard.
final class FrontMatterHeaderUIHost: UIView, FrontMatterHeaderHosting {
    private let controller: UIHostingController<FrontMatterHeader<EmptyView>>
    private let actions: FrontMatterHeaderActions
    private(set) var content = FrontMatterHeaderContent()

    init(actions: FrontMatterHeaderActions) {
        self.actions = actions
        controller = UIHostingController(rootView: Self.header(FrontMatterHeaderContent(), actions: actions))
        // The list sizes the host from `height(fittingWidth:)`; left to size itself, it would fight the slot's frame.
        controller.sizingOptions = []
        controller.view.backgroundColor = .clear
        super.init(frame: .zero)
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(controller.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    private static func header(_ content: FrontMatterHeaderContent, actions: FrontMatterHeaderActions) -> FrontMatterHeader<EmptyView> {
        FrontMatterHeader(content: content, actions: actions) { _, _ in EmptyView() }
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
        controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }

    func inputs() -> [FrontMatterInput] {
        []
    }

    var hasKeyboard: Bool {
        false
    }

    var editingInput: FrontMatterInput? {
        nil
    }

    var editingText: String? {
        nil
    }

    func text(of input: FrontMatterInput) -> String? {
        nil
    }

    func setText(_ text: String, of input: FrontMatterInput) {}

    func giveKeyboard(to input: FrontMatterInput) -> Bool {
        false
    }

    func abortEditing() {}

    func wrappedSize(of input: FrontMatterInput) -> CGSize? {
        nil
    }

    func followSelection(in input: FrontMatterInput) {}
}
