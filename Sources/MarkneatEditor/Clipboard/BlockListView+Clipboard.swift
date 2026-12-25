import AppKit
import MarkneatEditorCore
import MarkneatKit

extension BlockListView {
    /// Whether an Edit menu item can act now; `nil` for items this doesn't decide.
    func validateEditItem(_ item: any NSValidatedUserInterfaceItem, inBlock: Bool) -> Bool? {
        switch item.action {
        case #selector(NSText.copy(_:)):
            return engine.hasCopyableSelection
        case #selector(NSText.cut(_:)):
            return isEditable && engine.hasCopyableSelection
        case #selector(NSText.paste(_:)), #selector(NSTextView.pasteAsPlainText(_:)), #selector(NSTextView.pasteAsRichText(_:)):
            return engine.canPaste(asPlainText: item.action == #selector(NSTextView.pasteAsPlainText(_:)))
        case #selector(NSText.delete(_:)):
            return inBlock ? nil : isEditable && (engine.blockSelection != nil || engine.selection?.isEmpty == false)
        case #selector(NSText.selectAll(_:)):
            return engine.document.map { !$0.leaves.isEmpty } ?? false
        case #selector(MarkdownEditorActions.selectBlock(_:)):
            return engine.blockSelection == nil && engine.selectedRange() != nil
        case #selector(MarkdownEditorActions.duplicate(_:)):
            return isEditable && engine.blockSelection != nil
        case #selector(MarkdownEditorActions.indentListItem(_:)), #selector(MarkdownEditorActions.outdentListItem(_:)):
            return engine.canShiftSelectedItems(outward: item.action == #selector(MarkdownEditorActions.outdentListItem(_:)))
        case #selector(MarkdownEditorActions.moveBlockUp(_:)), #selector(MarkdownEditorActions.moveBlockDown(_:)):
            return engine.canMoveBlock(down: item.action == #selector(MarkdownEditorActions.moveBlockDown(_:)))
        case #selector(MarkdownEditorActions.exitCodeBlock(_:)):
            return engine.codeBlockWithCaret() != nil
        case #selector(MarkdownEditorActions.formatInline(_:)):
            return EditorCommandTag.format(item.tag).map(engine.canFormat) ?? false
        case #selector(MarkdownEditorActions.applyBlockStyle(_:)):
            return EditorCommandTag.style(item.tag).map(engine.canApplyBlockStyle) ?? false
        case #selector(MarkdownEditorActions.insertBlock(_:)):
            return EditorCommandTag.insert(item.tag).map(engine.canInsertBlock) ?? false
        case #selector(MarkdownEditorActions.tableCommand(_:)):
            return EditorCommandTag.table(item.tag).map(engine.canApplyTableCommand) ?? false
        case #selector(MarkdownEditorActions.editLink(_:)):
            return engine.linkableLeaf() != nil
        case #selector(MarkdownEditorActions.editSketch(_:)):
            return isEditable && engine.controller?.drawSketch != nil && Self.sketch(of: item) != nil
        case #selector(NSResponder.performTextFinderAction(_:)), #selector(NSTextView.performFindPanelAction(_:)):
            return validateFindAction(item)
        case #selector(NSResponder.showWritingTools(_:)):
            return engine.allowsWritingTools && (!inBlock || offersWritingTools)
        default:
            return validateTextChecking(item)
        }
    }
}

extension BlockListView {
    /// The Format and Insert actions' tag, from a menu item or the app's own sender.
    static func commandTag(of sender: Any?) -> Int? {
        (sender as? NSValidatedUserInterfaceItem)?.tag
    }

    func performFormatInline(_ sender: Any?) {
        if let format = Self.commandTag(of: sender).flatMap(EditorCommandTag.format) {
            engine.formatInline(format)
        }
    }

    func performBlockStyle(_ sender: Any?) {
        if let style = Self.commandTag(of: sender).flatMap(EditorCommandTag.style) {
            engine.applyBlockStyle(style)
        }
    }

    func performInsert(_ sender: Any?) {
        if let command = Self.commandTag(of: sender).flatMap(EditorCommandTag.insert) {
            engine.insertBlock(command)
        }
    }
}
