import AppKit
import MarkneatEditor
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The Format and Insert commands as the editors take them: each an action down the responder chain, to whichever
/// editor, or part of the rendered view, has the keyboard, with a tag naming the style or block (`EditorCommandTag`).
extension MenuCommand {
    var editorAction: (selector: Selector, tag: Int)? {
        let format = #selector(MarkdownFormattingActions.formatInline(_:))
        let style = #selector(MarkdownFormattingActions.applyBlockStyle(_:))
        let insert = #selector(MarkdownFormattingActions.insertBlock(_:))
        switch self {
        case .bold: return (format, EditorCommandTag.of(InlineFormat.bold))
        case .italic: return (format, EditorCommandTag.of(InlineFormat.italic))
        case .underline: return (format, EditorCommandTag.of(InlineFormat.underline))
        case .strikethrough: return (format, EditorCommandTag.of(InlineFormat.strikethrough))
        case .inlineCode: return (format, EditorCommandTag.of(InlineFormat.code))
        case .paragraph: return (style, EditorCommandTag.of(BlockStyle.paragraph))
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
            return (style, EditorCommandTag.of(BlockStyle.heading(headingLevel ?? 1)))
        case .codeBlock: return (style, EditorCommandTag.of(BlockStyle.codeBlock))
        case .bulletedList: return (style, EditorCommandTag.of(BlockStyle.bulletedList))
        case .numberedList: return (style, EditorCommandTag.of(BlockStyle.numberedList))
        case .taskList: return (style, EditorCommandTag.of(BlockStyle.taskList))
        case .quote: return (style, EditorCommandTag.of(BlockStyle.quote))
        case .link: return (#selector(MarkdownFormattingActions.editLink(_:)), 0)
        case .insertImage: return (insert, EditorCommandTag.of(InsertCommand.image))
        case .insertSketch: return (insert, EditorCommandTag.of(InsertCommand.sketch))
        case .insertTable: return (insert, EditorCommandTag.of(InsertCommand.table))
        case .insertDivider: return (insert, EditorCommandTag.of(InsertCommand.divider))
        case .insertCodeBlock: return (insert, EditorCommandTag.of(InsertCommand.codeBlock))
        case .insertTaskList: return (insert, EditorCommandTag.of(InsertCommand.taskList))
        case .insertQuote: return (insert, EditorCommandTag.of(InsertCommand.quote))
        case .insertFrontMatter: return (insert, EditorCommandTag.of(InsertCommand.frontMatter))
        case .insertTags: return (insert, EditorCommandTag.of(InsertCommand.tags))
        case .insertFootnote: return (insert, EditorCommandTag.of(InsertCommand.footnote))
        case .indent: return (#selector(MarkdownFormattingActions.indentListItem(_:)), 0)
        case .outdent: return (#selector(MarkdownFormattingActions.outdentListItem(_:)), 0)
        case .moveBlockUp: return (#selector(MarkdownFormattingActions.moveBlockUp(_:)), 0)
        case .moveBlockDown: return (#selector(MarkdownFormattingActions.moveBlockDown(_:)), 0)
        case .exitCodeBlock: return (#selector(MarkdownEditorActions.exitCodeBlock(_:)), 0)
        default: return nil
        }
    }

    /// Sends the command to the editor with the keyboard; it does nothing (a beep) where it can't act.
    @MainActor
    func sendToEditor() {
        guard let action = editorAction else {
            return
        }
        NSApp.sendAction(action.selector, to: nil, from: CommandSender(action: action.selector, tag: action.tag))
    }

    /// Whether the editor with the keyboard in `window` would act on the command now, as AppKit asks of a menu item
    /// before it shows: what the menus show as they open (`MenuTracking`). True for a command that isn't an editor's.
    @MainActor
    func isValid(in window: NSWindow) -> Bool {
        guard let action = editorAction else {
            return true
        }
        return window.validates(action.selector, tag: action.tag)
    }

    /// The command as a context menu's item: its title, key equivalent, action, and tag.
    @MainActor
    func contextMenuItem(showingShortcut: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: editorAction?.selector, keyEquivalent: "")
        item.tag = editorAction?.tag ?? 0
        item.showSymbol(symbol)
        if showingShortcut, let shortcut {
            item.keyEquivalent = String(shortcut.key)
            item.keyEquivalentModifierMask = shortcut.modifierFlags
        }
        return item
    }
}

extension MenuShortcut {
    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) {
            flags.insert(.command)
        }
        if modifiers.contains(.shift) {
            flags.insert(.shift)
        }
        if modifiers.contains(.option) {
            flags.insert(.option)
        }
        if modifiers.contains(.control) {
            flags.insert(.control)
        }
        return flags
    }
}

extension TableCommand {
    /// Sends the command to the rendered view, which beeps outside a table.
    @MainActor
    func sendToEditor() {
        let action = #selector(MarkdownEditorActions.tableCommand(_:))
        NSApp.sendAction(action, to: nil, from: CommandSender(action: action, tag: EditorCommandTag.of(self)))
    }

    /// Whether the rendered view in `window` would act on the command now (`MenuCommand.isValid(in:)`).
    @MainActor
    func isValid(in window: NSWindow) -> Bool {
        window.validates(#selector(MarkdownEditorActions.tableCommand(_:)), tag: EditorCommandTag.of(self))
    }
}

extension NSWindow {
    /// Whether the responder chain from the keyboard takes `selector`, with a sender tagged `tag`, and would act on it
    /// now: the first responder in it that answers `selector` validates it, as AppKit validates a menu item sent there.
    @MainActor
    func validates(_ selector: Selector, tag: Int) -> Bool {
        var responder = firstResponder
        while let current = responder {
            if current.responds(to: selector) {
                return (current as? NSUserInterfaceValidations)?.validateUserInterfaceItem(CommandSender(action: selector, tag: tag)) ?? true
            }
            responder = current.nextResponder
        }
        return false
    }
}

extension EditorCommandRoute {
    /// Down the responder chain (`MenuCommand.sendToEditor`), asking the editor in `window` which would act while a menu
    /// is open (`MenuTracking`).
    @MainActor
    static func responderChain(of window: WorkspaceWindowModel?, menus: MenuTracking) -> EditorCommandRoute {
        EditorCommandRoute { $0.sendToEditor() } validator: {
            guard menus.isTracking, let hostWindow = window?.hostWindow else {
                return nil
            }
            return { $0.isValid(in: hostWindow) }
        }
    }
}

/// The sender of a command from a SwiftUI menu or the toolbar: the editors read its tag as they would a menu item's.
final class CommandSender: NSObject, NSValidatedUserInterfaceItem {
    let action: Selector?
    let tag: Int

    init(action: Selector, tag: Int) {
        self.action = action
        self.tag = tag
    }
}

extension MenuCommand {
    /// The find bar action a Find command performs (`NSTextFinder.Action`), sent as its sender's tag the way AppKit's own
    /// Find items send it, so the rendered view and source mode's text view both answer it.
    var finderAction: NSTextFinder.Action? {
        switch self {
        case .find: .showFindInterface
        case .findAndReplace: .showReplaceInterface
        case .findNext: .nextMatch
        case .findPrevious: .previousMatch
        case .useSelectionForFind: .setSearchString
        default: nil
        }
    }
}

/// The Format and Insert items leading both editors' context menus, with the menu bar's titles and key equivalents.
enum EditorContextMenu {
    @MainActor
    static func items() -> [NSMenuItem] {
        let blockStyle = NSMenuItem(title: "Block Style", action: nil, keyEquivalent: "")
        blockStyle.submenu = NSMenu(title: "Block Style")
        blockStyle.showSymbol(MenuCommand.blockStyleSymbol)
        for command in MenuCommand.blockStyleCommands {
            blockStyle.submenu?.addItem(command.contextMenuItem())
        }
        blockStyle.submenu?.addItem(.separator())
        for command in MenuCommand.listCommands {
            blockStyle.submenu?.addItem(command.contextMenuItem())
        }
        blockStyle.submenu?.addItem(.separator())
        for command in MenuCommand.nestingCommands {
            blockStyle.submenu?.addItem(command.contextMenuItem())
        }
        let insert = NSMenuItem(title: "Insert", action: nil, keyEquivalent: "")
        insert.submenu = NSMenu(title: "Insert")
        insert.showSymbol(MenuCommand.insertSymbol)
        // Link… shows ⌘K once, beside the styles.
        for command in MenuCommand.insertCommands where command != .link {
            insert.submenu?.addItem(command.contextMenuItem())
        }
        return MenuCommand.inlineCommands.map { $0.contextMenuItem() } + [.separator(), blockStyle, insert]
    }
}
