import AppKit
import MarkneatKit

/// Format menu actions, which the list answers for the caret's block.
extension TextBlockView {
    func indentListItem(_ sender: Any?) {
        list?.engine.shiftSelectedItems(outward: false)
    }

    func outdentListItem(_ sender: Any?) {
        list?.engine.shiftSelectedItems(outward: true)
    }

    func moveBlockUp(_ sender: Any?) {
        list?.engine.moveBlock(down: false)
    }

    func moveBlockDown(_ sender: Any?) {
        list?.engine.moveBlock(down: true)
    }

    func exitCodeBlock(_ sender: Any?) {
        list?.engine.exitCodeBlock()
    }

    func formatInline(_ sender: Any?) {
        list?.performFormatInline(sender)
    }

    func applyBlockStyle(_ sender: Any?) {
        list?.performBlockStyle(sender)
    }

    func insertBlock(_ sender: Any?) {
        list?.performInsert(sender)
    }

    func editLink(_ sender: Any?) {
        list?.engine.editLink()
    }

    func tableCommand(_ sender: Any?) {
        list?.performTableCommand(sender)
    }

    func editSketch(_ sender: Any?) {
        list?.performEditSketch(sender)
    }

    /// AppKit's own Underline (a Touch Bar's, a service's) is Markneat's: an underline span, not a font attribute.
    override func underline(_ sender: Any?) {
        list?.engine.formatInline(.underline)
    }

    /// A right-click inside the list's selection across blocks keeps it, with the canvas's menu for it (Writing Tools
    /// across those blocks among its items), where AppKit would select the word under the pointer in this block alone.
    override func rightMouseDown(with event: NSEvent) {
        if !showsDocumentMenu(for: event) {
            super.rightMouseDown(with: event)
        }
    }

    /// Shows the canvas's menu for a right-click or Control-click inside the list's selection, returning whether it did.
    func showsDocumentMenu(for event: NSEvent) -> Bool {
        guard let list, list.selectionHolds(event, in: self), let menu = list.canvas.menu(for: event) else {
            return false
        }
        NSMenu.popUpContextMenu(menu, with: event, for: list.canvas)
        return true
    }

    /// The Format and Insert items lead a block's context menu (`insertFormattingItems(_:into:for:)`).
    override func menu(for event: NSEvent) -> NSMenu? {
        // Inside the list's selection across blocks, its menu, however AppKit asks (a Control-click may come here first).
        if let list, list.selectionHolds(event, in: self) {
            return list.canvas.menu(for: event)
        }
        // AppKit selects the word under the pointer, which a correction from the menu then replaces.
        list?.commitMarkedText()
        list?.engine.caretMovedByHand()
        let menu = super.menu(for: event) ?? NSMenu()
        var items = list?.controller?.contextMenuItems?() ?? []
        if tableLook != nil {
            items.append(Self.tableMenuItem())
        }
        if let sketch = list?.editSketchItem(for: event) {
            items.append(sketch)
        }
        list?.addWritingToolsItems(to: menu)
        insertFormattingItems(items, into: menu, for: event)
        return menu
    }
}

/// Key commands, which the list takes first (`BlockListView.perform(_:in:)`), telling VoiceOver what each moves the
/// selection by.
extension TextBlockView {
    override func doCommand(by selector: Selector) {
        guard let list else {
            super.doCommand(by: selector)
            return
        }
        if keyModifiers != nil, let keyboard = list.keyboardMoved(from: self) {
            keyboard.doCommand(by: selector, modifiers: keyModifiers)
            return
        }
        list.reportingSelectionChange(AccessibilityTextChange(command: selector)) {
            perform(command: selector)
        }
    }

    private func perform(command selector: Selector) {
        // macOS binds ⇧Return to `insertNewline:`, as it does Return; in a paragraph or heading it's a line break within
        // the block, the command ⌃Return gives, and taken the same way (a composition lands first), not a new block.
        if selector == #selector(insertNewline(_:)), isInline, keyModifiers?.contains(.shift) == true {
            doCommand(by: #selector(insertLineBreak(_:)))
            return
        }
        if list?.perform(selector, in: self) == true {
            return
        }
        super.doCommand(by: selector)
        if selector == #selector(moveUpAndModifySelection(_:)) || selector == #selector(moveDownAndModifySelection(_:)) {
            lowerEndIsUpstream = selectionAffinity == .upstream && selectedRange().length > 0
        }
    }

    /// `doCommand(by:)` for a key another view took (the canvas, over a selection), with that key's `modifiers`.
    func doCommand(by selector: Selector, modifiers: NSEvent.ModifierFlags?) {
        keyModifiers = modifiers
        defer { keyModifiers = nil }
        doCommand(by: selector)
    }
}
