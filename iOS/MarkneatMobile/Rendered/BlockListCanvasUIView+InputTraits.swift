import MarkneatEditorCore
import MarkneatKit
import UIKit

extension BlockListCanvasUIView {
    /// The keyboard copies the traits as it takes the canvas, so a change while it's up needs it to read them again.
    /// With no block to type in they're kept: defaults would stick when the keyboard comes back to its block without
    /// `take(_:)`.
    func followInputTraits() {
        guard let leaf = editedLeaf ?? leafTypedOverSelection, let document = list?.engine.document else {
            return
        }
        let asTyped = Self.isSource(document.leaves[leaf].kind)
        let capitalization: UITextAutocapitalizationType = asTyped ? .none : .sentences
        let correction: UITextAutocorrectionType = asTyped ? .no : .default
        guard autocapitalizationType != capitalization || autocorrectionType != correction else {
            return
        }
        autocapitalizationType = capitalization
        autocorrectionType = correction
        reloadInputViews()
    }

    /// Where typing over the list's selection lands, as `DocumentEdit.delete(from:to:whole:)` leaves the caret in its usual
    /// cases: a block the selection takes whole goes.
    private var leafTypedOverSelection: Int? {
        guard holdsSelection, isFirstResponder, let engine = list?.engine, let selection = engine.selection,
              let document = engine.document else {
            return nil
        }
        let start = selection.start.index
        return engine.selectsWhole(document.leaves[start]) ? selection.end.index : start
    }

    private static func isSource(_ kind: LeafKind) -> Bool {
        switch kind {
        case .code, .htmlBlock, .frontMatter:
            true
        case .raw(let reason):
            reason != .footnoteDefinition
        case .paragraph, .heading, .empty, .tableRow, .thematicBreak:
            false
        }
    }
}

extension UIView {
    /// Has the keyboard read changed traits again. Later, as it may be SwiftUI's update changing them (`iOS/AGENTS.md`).
    func rereadInputTraits() {
        Task {
            if isFirstResponder {
                reloadInputViews()
            }
        }
    }
}
