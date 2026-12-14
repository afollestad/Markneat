import MarkneatEditorCore
import UIKit

extension BlockListUIView {
    override var accessibilityElements: [Any]? {
        get {
            let header = (engine.frontMatterHeader?.host as? UIView).flatMap { $0.isHidden ? nil : [$0] } ?? []
            return header + [canvas] + subviews.filter { $0 is any ListOverlay && !$0.isHidden }
        }
        set {}
    }
}
