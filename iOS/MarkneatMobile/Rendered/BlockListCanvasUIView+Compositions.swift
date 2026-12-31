import UIKit

extension BlockListCanvasUIView {
    /// Draws the caret where a step of a composition, or its end, put it. UIKit turns its caret off once the step returns,
    /// and reads the selection anew only when told of a change, which would reach the input method, or when turned on.
    func followCompositionCaret() {
        Task { [weak self] in
            self?.selectionDisplay?.isActivated = false
            self?.followSelectionDisplay()
            self?.selectionDisplay?.layoutManagedSubviews()
        }
    }
}
