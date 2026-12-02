import AppKit
import MarkneatKit

/// Format menu actions, which the list answers for the caret's block.
extension TextBlockView {
    func indentListItem(_ sender: Any?) {
        list?.shiftSelectedItems(outward: false)
    }

    func outdentListItem(_ sender: Any?) {
        list?.shiftSelectedItems(outward: true)
    }

    func moveBlockUp(_ sender: Any?) {
        list?.moveBlock(down: false)
    }

    func moveBlockDown(_ sender: Any?) {
        list?.moveBlock(down: true)
    }

    func exitCodeBlock(_ sender: Any?) {
        list?.exitCodeBlock()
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
        list?.editLink()
    }

    func tableCommand(_ sender: Any?) {
        list?.performTableCommand(sender)
    }

    /// AppKit's own Underline (a Touch Bar's, a service's) is Markneat's: an underline span, not a font attribute.
    override func underline(_ sender: Any?) {
        list?.formatInline(.underline)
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

    /// The Format and Insert items lead a block's context menu, before AppKit's own (Look Up, Spelling and Grammar,
    /// Writing Tools), but after its proofing items over a misspelled word or a phrase grammar flags: other Mac apps
    /// lead with a word's guesses, Ignore, and Learn.
    override func menu(for event: NSEvent) -> NSMenu? {
        // Inside the list's selection across blocks, its menu, however AppKit asks (a Control-click may come here first).
        if let list, list.selectionHolds(event, in: self) {
            return list.canvas.menu(for: event)
        }
        let menu = super.menu(for: event) ?? NSMenu()
        var items = list?.controller?.contextMenuItems?() ?? []
        if tableLook != nil {
            items.append(Self.tableMenuItem())
        }
        list?.addWritingToolsItems(to: menu)
        guard !items.isEmpty else {
            return menu
        }
        // Over a word the block marks: AppKit offers guesses for any word it doesn't know, in code and links too.
        let start = marksWord(under: event) ? Self.proofingEnd(in: menu) : 0
        for (offset, item) in (items + [.separator()]).enumerated() {
            menu.insertItem(item, at: start + offset)
        }
        return menu
    }

    /// Where AppKit's proofing items at the top of `menu` end, past the separator after them, or 0 without any. They're
    /// told by their actions' names (`_changeSpellingFromMenu:`, `_ignoreGrammarFromMenu:`), which AppKit doesn't
    /// promise to keep, and No Guesses Found, which does nothing: renamed, they'd follow the Format and Insert items.
    private static func proofingEnd(in menu: NSMenu) -> Int {
        var end = 0
        for (index, item) in menu.items.enumerated() where !item.isSeparatorItem {
            guard isProofing(item) else {
                break
            }
            end = index + 1
        }
        if end > 0, end < menu.items.count, menu.items[end].isSeparatorItem {
            end += 1
        }
        return end
    }

    /// Whether the character under `event` is marked misspelled, or in a phrase grammar flags.
    private func marksWord(under event: NSEvent) -> Bool {
        guard let offset = characterIndex(under: event),
              let state = layoutManager?.temporaryAttribute(.spellingState, atCharacterIndex: offset, effectiveRange: nil) as? Int else {
            return false
        }
        return state != 0
    }

    private static func isProofing(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else {
            return !item.isEnabled && item.submenu == nil
        }
        let name = NSStringFromSelector(action)
        return ["Spelling", "Grammar", "Proofreading"].contains { name.contains($0) }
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
    }

    /// `doCommand(by:)` for a key another view took (the canvas, over a selection), with that key's `modifiers`.
    func doCommand(by selector: Selector, modifiers: NSEvent.ModifierFlags?) {
        keyModifiers = modifiers
        defer { keyModifiers = nil }
        doCommand(by: selector)
    }
}
