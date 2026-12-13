import MarkneatEditorCore
import MarkneatUI
import SwiftUI
import UIKit

/// What takes the Format and Insert commands: the editor with the keyboard, which UIKit finds down the responder chain
/// from it. A responder whose `canPerformAction` refuses the action is passed over.
@objc protocol EditorCommandTarget {
    /// The command whose index in `MenuCommand.allCases` is the sender's `propertyList`.
    func runEditorCommand(_ sender: UICommand)
}

extension MenuCommand {
    /// Sends the command down the responder chain, as its key does: it does nothing where nothing can act on it.
    @MainActor
    func sendToEditor() {
        let action = #selector(EditorCommandTarget.runEditorCommand(_:))
        let sender = UICommand(title: title, action: action, propertyList: MenuCommand.allCases.firstIndex(of: self))
        UIApplication.shared.sendAction(action, to: nil, from: sender, for: nil)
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

    var body: some Commands {
        CommandGroup(replacing: .textFormatting) {
            FormatMenuItems(window: window, route: .responderChain) {}
        }
        CommandMenu("Insert") {
            InsertMenuItems(window: window, route: .responderChain)
        }
    }
}
