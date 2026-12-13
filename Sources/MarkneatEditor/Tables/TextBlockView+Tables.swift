import AppKit
import MarkneatEditorCore
import MarkneatKit

/// A table row's text view, whose cells' breaks are its structure (`TypingBlock+Cells.swift`).
extension TextBlockView {
    /// A triple-click in a table row selects its cell's text, not the break after it, which is the row's structure: with
    /// it, the selection would reach into the next cell, where ⌘K, or an address pasted over it, has no link to make.
    override func selectionRange(forProposedRange proposed: NSRange, granularity: NSSelectionGranularity) -> NSRange {
        let range = super.selectionRange(forProposedRange: proposed, granularity: granularity)
        guard tableLook != nil, granularity == .selectByParagraph, range.length > 0, let storage = textStorage,
              BlockRenderer.cellEnds(in: storage).contains(NSMaxRange(range) - 1) else {
            return range
        }
        return NSRange(location: range.location, length: range.length - 1)
    }

    /// A table row's Table ▸ submenu: Format ▸ Table's commands (`TableCommand`), which have no shortcuts.
    static func tableMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Table", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Table")
        let groups: [[TableCommand]] = [
            [.addRowAbove, .addRowBelow, .deleteRow], [.addColumnBefore, .addColumnAfter, .deleteColumn], [.alignLeft, .alignCenter, .alignRight],
            [.deleteTable]
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 {
                submenu.addItem(.separator())
            }
            for command in group {
                let entry = NSMenuItem(title: command.title, action: #selector(tableCommand(_:)), keyEquivalent: "")
                entry.tag = EditorCommandTag.of(command)
                submenu.addItem(entry)
            }
        }
        item.submenu = submenu
        return item
    }
}
