import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The edit menu's and the keyboard's Edit actions, over whatever's selected, as the Mac's take them
/// (`BlockListEngine+Clipboard.swift`).
extension BlockListCanvasUIView {
    /// Whether `action`, one of these, can act now; `nil` for any other. Only with the keyboard: an input on the canvas
    /// (the front matter header's) has it in its responder chain, and one it refuses (Select All, empty) would act here.
    func canPerformEditAction(_ action: Selector) -> Bool? {
        guard let engine = list?.engine else {
            return nil
        }
        let canAct: Bool
        switch action {
        case #selector(copy(_:)):
            canAct = engine.hasCopyableSelection
        case #selector(cut(_:)):
            canAct = engine.isEditable && engine.hasCopyableSelection
        case #selector(paste(_:)), #selector(pasteAndMatchStyle(_:)):
            canAct = engine.canPaste(asPlainText: action == #selector(pasteAndMatchStyle(_:)))
        case #selector(selectAll(_:)):
            canAct = engine.document.map { !$0.leaves.isEmpty } ?? false
        case #selector(select(_:)):
            canAct = wordAtCaret() != nil
        default:
            return nil
        }
        return isFirstResponder && canAct
    }

    override func copy(_ sender: Any?) {
        list?.engine.copySelection()
    }

    override func cut(_ sender: Any?) {
        list?.engine.cutSelection()
    }

    override func paste(_ sender: Any?) {
        settleInput()
        list?.engine.paste(asPlainText: false)
    }

    override func pasteAndMatchStyle(_ sender: Any?) {
        settleInput()
        list?.engine.paste(asPlainText: true)
    }

    override func selectAll(_ sender: Any?) {
        settleInput()
        list?.engine.selectAll()
    }

    override func select(_ sender: Any?) {
        settleInput()
        if let word = wordAtCaret() {
            list?.engine.caretMovedByHand()
            list?.engine.select(anchor: word.lower, focus: word.upper)
        }
    }

    /// The Format and Insert items after the system's own edit commands, while the document takes them.
    func editMenu(for textRange: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        var items = isEditable ? list?.controller?.contextMenuItems?() ?? [] : []
        // A table row's own, as on the Mac: none for a selection across blocks, which the canvas holds.
        if editedBlock?.tableLook != nil {
            items.append(EditorEditMenu.tableMenu())
        }
        return EditorEditMenu.menu(suggestedActions, adding: items)
    }

    /// The word the caret is in or just after, which the edit menu's Select selects.
    private func wordAtCaret() -> PlaceRange? {
        guard let caret = selectedTextRange, caret.isEmpty else {
            return nil
        }
        let word = tokenizer.rangeEnclosingPosition(caret.start, with: .word, inDirection: .storage(.backward))
            ?? tokenizer.rangeEnclosingPosition(caret.start, with: .word, inDirection: .storage(.forward))
        return (word as? PlaceRange).flatMap { $0.isEmpty ? nil : $0 }
    }
}
