import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// What takes the Format and Insert commands: the editor with the keyboard, which UIKit finds down the responder chain
/// from it. A responder whose `canPerformAction` refuses the action is passed over.
@objc protocol EditorCommandTarget {
    /// The command whose index in `MenuCommand.allCases` is the sender's `propertyList`.
    func runEditorCommand(_ sender: UICommand)
}

/// What takes the Table commands: the rendered view with the keyboard, apart from `EditorCommandTarget` so source mode
/// never takes them.
@objc protocol TableCommandTarget {
    /// The command whose `rawValue` is the sender's `propertyList`.
    func runTableCommand(_ sender: UICommand)
}

extension TableCommand {
    /// Sends the command down the responder chain: it does nothing outside a table.
    @MainActor
    func sendToEditor() {
        UIApplication.shared.sendAction(#selector(TableCommandTarget.runTableCommand(_:)), to: nil, from: editorCommand, for: nil)
    }

    var editorCommand: UICommand {
        UICommand(
            title: title, image: UIImage(systemName: symbolName), action: #selector(TableCommandTarget.runTableCommand(_:)), propertyList: rawValue
        )
    }

    static func of(_ sender: Any?) -> TableCommand? {
        ((sender as? UICommand)?.propertyList as? Int).flatMap(TableCommand.init(rawValue:))
    }
}

extension MenuCommand {
    /// Sends the command down the responder chain, as its key does: it does nothing where nothing can act on it.
    @MainActor
    func sendToEditor() {
        UIApplication.shared.sendAction(#selector(EditorCommandTarget.runEditorCommand(_:)), to: nil, from: editorCommand, for: nil)
    }

    /// The command as a menu's item, which UIKit sends down the responder chain. Not a `UIKeyCommand` for its shortcut:
    /// edit and toolbar menus show none.
    var editorCommand: UICommand {
        UICommand(
            title: title,
            image: symbol.flatMap { UIImage(systemName: $0) },
            action: #selector(EditorCommandTarget.runEditorCommand(_:)),
            propertyList: MenuCommand.allCases.firstIndex(of: self)
        )
    }

    static func of(_ sender: Any?) -> MenuCommand? {
        guard let index = (sender as? UICommand)?.propertyList as? Int, allCases.indices.contains(index) else {
            return nil
        }
        return allCases[index]
    }

    /// The shortcuts of the commands `includes` takes, ahead of UIKit's own (⌘B, ⌘I, ⌘U). Untitled, as the menu bar's
    /// items name them.
    static func keyCommands(where includes: (MenuCommand) -> Bool) -> [UIKeyCommand] {
        allCases.enumerated().compactMap { index, command in
            guard includes(command), let shortcut = command.shortcut else {
                return nil
            }
            let key = UIKeyCommand(
                title: "",
                action: #selector(EditorCommandTarget.runEditorCommand(_:)),
                input: shortcut.input,
                modifierFlags: shortcut.modifierFlags,
                propertyList: index
            )
            key.wantsPriorityOverSystemBehavior = true
            return key
        }
    }
}

/// The Format and Insert items both editors' edit menus show (`EditorController.contextMenuItems`), as the Mac's context
/// menus do, under one item: the edit menu is a row.
enum EditorEditMenu {
    @MainActor
    static func items() -> [UIMenuElement] {
        let blockStyle = UIMenu(title: "Block Style", image: UIImage(systemName: MenuCommand.blockStyleSymbol), children: [
            UIMenu(options: .displayInline, children: MenuCommand.blockStyleCommands.map(\.editorCommand)),
            UIMenu(options: .displayInline, children: MenuCommand.listCommands.map(\.editorCommand)),
            UIMenu(options: .displayInline, children: MenuCommand.nestingCommands.map(\.editorCommand))
        ])
        // Link… shows once, beside the styles.
        let insert = UIMenu(
            title: "Insert", image: UIImage(systemName: MenuCommand.insertSymbol),
            children: MenuCommand.insertCommands.filter { $0 != .link }.map(\.editorCommand)
        )
        let inline = UIMenu(options: .displayInline, children: MenuCommand.inlineCommands.map(\.editorCommand))
        return [UIMenu(title: "Format", children: [inline, blockStyle, insert])]
    }

    /// A table row's Table menu, after Format, as the Mac's context menu puts it after Insert.
    static func tableMenu() -> UIMenu {
        UIMenu(title: "Table", image: UIImage(systemName: InsertCommand.table.symbolName), children: TableCommand.menuGroups.map { group in
            UIMenu(options: .displayInline, children: group.map(\.editorCommand))
        })
    }

    /// `suggested`, the system's own items, with `items` after its edit commands.
    static func menu(_ suggested: [UIMenuElement], adding items: [UIMenuElement]) -> UIMenu {
        var children = suggested
        let edit = suggested.firstIndex { ($0 as? UIMenu)?.identifier == .standardEdit }
        children.insert(contentsOf: items, at: edit.map { $0 + 1 } ?? suggested.count)
        return UIMenu(children: children)
    }
}

extension EditorCommandRoute {
    /// The menus never validate as they open: a command that can't act does nothing.
    static let responderChain = EditorCommandRoute { $0.sendToEditor() } validator: { nil }
}

extension MenuShortcut {
    var input: String {
        switch key {
        case KeyEquivalent.upArrow.character: UIKeyCommand.inputUpArrow
        case KeyEquivalent.downArrow.character: UIKeyCommand.inputDownArrow
        default: String(key)
        }
    }

    var modifierFlags: UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.command) {
            flags.insert(.command)
        }
        if modifiers.contains(.shift) {
            flags.insert(.shift)
        }
        if modifiers.contains(.option) {
            flags.insert(.alternate)
        }
        if modifiers.contains(.control) {
            flags.insert(.control)
        }
        return flags
    }
}

struct EditorMenus: Commands {
    @FocusedValue(\.workspaceWindow) private var window
    @FocusedValue(\.settingsPresenter) private var settings

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(MenuCommand.settings.title) { settings?.open() }
                .menuShortcut(.settings)
                .disabled(settings == nil)
        }
        // As the Mac's: SwiftUI's New Window there would take ⌘N too.
        CommandGroup(replacing: .newItem) {
            // In the sidebar's + menu's folder (`WorkspaceSidebar`).
            Button(MenuCommand.newFile.title) {
                Task { await window?.newFile(in: window?.selectedNote.map(WorkspacePaths.parent(of:)) ?? "") }
            }
            .menuShortcut(.newFile)
            .disabled(window?.reachesFolder != true)
            Button(MenuCommand.newLockedNote.title) {
                Task { await window?.newFile(in: window?.selectedNote.map(WorkspacePaths.parent(of:)) ?? "", isLocked: true) }
            }
            .disabled(window?.reachesFolder != true)
            Button(MenuCommand.open.title) { Task { await window?.chooseAndOpen() } }
                .menuShortcut(.open)
                .disabled(window == nil)
            Button(MenuCommand.quickOpen.title) { window?.showQuickOpen() }
                .menuShortcut(.quickOpen)
                .disabled(window?.reachesFolder != true)
            Divider()
            LockMenuItems(window: window, notes: window?.services.notes)
        }
        CommandGroup(replacing: .printItem) {
            // As the share sheet's Print…, once the whole note has parsed.
            Button(MenuCommand.printDocument.title) { Task { await window?.printDocument() } }
                .menuShortcut(.printDocument)
                .disabled(window?.document?.session?.phase != .ready || window?.document?.session?.isShut == true || window?.isPrinting == true)
        }
        // Never `.textEditing`: it adds the system's Find menu, whose ⌘E (Use Selection for Find) is Inline Code's, and UIKit
        // turns away a whole menu for one shortcut another has.
        CommandGroup(after: .pasteboard) {
            FindMenu(window: window)
        }
        CommandGroup(after: .sidebar) {
            ViewToggleMenuItems(window: window)
        }
        // As the Mac's: without it iPadOS shows no Format menu.
        TextFormattingCommands()
        CommandGroup(replacing: .textFormatting) {
            FormatMenuItems(window: window, route: .responderChain) {
                TableMenu(window: window)
            }
        }
        CommandMenu("Insert") {
            InsertMenuItems(window: window, route: .responderChain)
        }
        CommandGroup(after: .help) {
            PrivacyPolicyLink()
        }
    }
}

/// Edit ▸ Find.
private struct FindMenu: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        Menu("Find") {
            Group {
                item(.find) { $0.presentFindNavigator(showingReplace: false) }
                item(.findAndReplace) { $0.presentFindNavigator(showingReplace: true) }
                    .disabled(window?.document?.session?.isEditable != true)
                item(.findNext) { $0.findNext() }
                item(.findPrevious) { $0.findPrevious() }
                // The rendered view has none.
                Button(MenuCommand.useSelectionForFind.title) {
                    UIApplication.shared.sendAction(#selector(UIResponder.useSelectionForFind(_:)), to: nil, from: nil, for: nil)
                }
                .disabled(window?.showsSource != true)
            }
            .disabled(window?.document?.session.map(\.isShut) != false || window?.hidesEditor == true || window?.showsQuickOpen == true)
            Divider()
            Button(MenuCommand.findInWorkspace.title) { window?.findInWorkspace() }
                .menuShortcut(.findInWorkspace)
                .disabled(window?.reachesFolder != true)
        }
    }

    /// Straight to the note's find: the responder chain misses it while the sidebar or nothing has the keyboard.
    private func item(_ command: MenuCommand, _ act: @escaping (UIFindInteraction) -> Void) -> some View {
        Button(command.title) {
            guard let find = window?.findInteraction, let host = find.view?.window, host.rootViewController?.presentedViewController == nil else {
                return
            }
            act(find)
        }
        .menuShortcut(command)
    }
}

extension WorkspaceWindowModel {
    /// Find over the open note, in the editor that shows it.
    var findInteraction: UIFindInteraction? {
        showsSource
            ? (document?.editor.host as? SourceTextView)?.findInteraction
            : (document?.renderedEditor.engine?.host as? BlockListUIView)?.findInteraction
    }
}

/// Its own view, so the caret entering or leaving a table redraws only this menu.
private struct TableMenu: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        Menu("Table", systemImage: InsertCommand.table.symbolName) {
            TableMenuItems { $0.sendToEditor() }
        }
        // Off outside a table as a whole: these menus can't ask the editor about each item as they open.
        .disabled(window?.takesRenderedCommands != true || window?.document?.selectionIsInTable != true)
    }
}
