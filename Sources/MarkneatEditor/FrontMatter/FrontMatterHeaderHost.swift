import AppKit
import SwiftUI

/// The front matter header on the canvas, over its block's slot.
final class FrontMatterHeaderHost: NSView {
    private let controller: NSHostingController<FrontMatterHeader>
    private let onEditYAML: () -> Void
    private(set) var content = FrontMatterHeaderContent()

    init(onEditYAML: @escaping () -> Void) {
        self.onEditYAML = onEditYAML
        controller = NSHostingController(rootView: FrontMatterHeader(content: FrontMatterHeaderContent(), onEditYAML: onEditYAML))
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

    /// Shows `content`, as a new root view rather than through observation: an observed change reaches the view only on
    /// a later turn of the run loop, after `height(fittingWidth:)` would have measured the content before it. Returns
    /// whether it changed.
    @discardableResult
    func show(_ content: FrontMatterHeaderContent) -> Bool {
        guard content != self.content else {
            return false
        }
        self.content = content
        controller.rootView = FrontMatterHeader(content: content, onEditYAML: onEditYAML)
        return true
    }

    /// How tall the header stands `width` points wide.
    func height(fittingWidth width: CGFloat) -> CGFloat {
        controller.sizeThatFits(in: NSSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
    }
}
