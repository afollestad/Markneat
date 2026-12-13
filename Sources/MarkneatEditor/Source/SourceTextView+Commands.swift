import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Format and Insert in source mode, from the menus: each action's `FormatCommand`, which the host runs
/// (`SourceTextHosting+Commands.swift`).
extension SourceTextView: MarkdownFormattingActions {
    func indentListItem(_ sender: Any?) {
        run(.indent)
    }

    func outdentListItem(_ sender: Any?) {
        run(.outdent)
    }

    func moveBlockUp(_ sender: Any?) {
        run(.moveUp)
    }

    func moveBlockDown(_ sender: Any?) {
        run(.moveDown)
    }

    func formatInline(_ sender: Any?) {
        run(#selector(formatInline(_:)), from: sender)
    }

    func applyBlockStyle(_ sender: Any?) {
        run(#selector(applyBlockStyle(_:)), from: sender)
    }

    func insertBlock(_ sender: Any?) {
        run(#selector(insertBlock(_:)), from: sender)
    }

    func editLink(_ sender: Any?) {
        run(.insert(.link))
    }

    /// AppKit's own Underline (a Touch Bar's, a service's) is Markneat's: an underline span, not a font attribute.
    override func underline(_ sender: Any?) {
        run(.toggle(.underline))
    }

    /// The Format and Insert items lead the context menu (`insertFormattingItems(_:into:for:)`).
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        insertFormattingItems(controller?.contextMenuItems?() ?? [], into: menu, for: event)
        return menu
    }

    /// Whether a Format or Insert item can act now; `nil` for items this doesn't decide.
    func validateFormattingItem(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        guard let action = item.action, Self.taggedActions.contains(action) || Self.plainCommands[action] != nil else {
            return nil
        }
        return Self.command(for: action, tag: item.tag).map(canRun) ?? false
    }

    private func run(_ action: Selector, from sender: Any?) {
        if let tag = (sender as? NSValidatedUserInterfaceItem)?.tag, let command = Self.command(for: action, tag: tag) {
            run(command)
        }
    }

    /// The command an action sends with `tag`, or nil for a tag naming none.
    private static func command(for action: Selector, tag: Int) -> FormatCommand? {
        switch action {
        case #selector(formatInline(_:)):
            EditorCommandTag.format(tag).map(FormatCommand.toggle)
        case #selector(applyBlockStyle(_:)):
            EditorCommandTag.style(tag).map(FormatCommand.style)
        case #selector(insertBlock(_:)):
            EditorCommandTag.insert(tag).map(FormatCommand.insert)
        default:
            plainCommands[action]
        }
    }

    /// The actions whose sender's tag names the command (`EditorCommandTag`).
    private static let taggedActions: Set<Selector> = [
        #selector(formatInline(_:)), #selector(applyBlockStyle(_:)), #selector(insertBlock(_:))
    ]

    private static let plainCommands: [Selector: FormatCommand] = [
        #selector(indentListItem(_:)): .indent,
        #selector(outdentListItem(_:)): .outdent,
        #selector(moveBlockUp(_:)): .moveUp,
        #selector(moveBlockDown(_:)): .moveDown,
        #selector(editLink(_:)): .insert(.link)
    ]

    // MARK: SourceTextHosting

    func replace(_ changes: [SourceEdit.Change], named name: String) -> Bool {
        guard let textStorage else {
            return false
        }
        let ranges = changes.map { NSRange(location: $0.range.lowerBound, length: $0.range.count) }
        breakUndoCoalescing()
        guard shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: changes.map(\.text)) else {
            return false
        }
        textStorage.beginEditing()
        // From the end, so each range is still where the text before the edit had it.
        for (range, change) in zip(ranges, changes).reversed() {
            textStorage.replaceCharacters(in: range, with: NSAttributedString(string: change.text, attributes: typingAttributes))
        }
        textStorage.endEditing()
        didChangeText()
        undoManager?.setActionName(name)
        breakUndoCoalescing()
        return true
    }

    func beep() {
        NSSound.beep()
    }
}
