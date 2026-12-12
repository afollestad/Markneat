import AppKit
import MarkneatEditorCore
import SwiftUI

extension NSHostingView: ListOverlay {
    package var size: CGSize {
        frame.size
    }

    package var hasKeyboard: Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: self) == true
    }

    package func focusField(last: Bool) {
        layoutSubtreeIfNeeded()
        let fields = textFields(in: self).filter(\.isEditable)
        if let field = last ? fields.last : fields.first {
            window?.makeFirstResponder(field)
        }
    }
}

private func textFields(in view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
}
