import MarkneatUI
import SwiftUI

/// Clicking an item leaves the keyboard where it was, so the styles go to the selection being formatted.
struct FormattingToolbar: ToolbarContent {
    let model: WorkspaceWindowModel
    let menus: MenuTracking

    /// The inline styles' buttons and their symbols.
    private static let formats: [(command: MenuCommand, symbol: String)] = [
        (.bold, "bold"), (.italic, "italic"), (.underline, "underline"), (.strikethrough, "strikethrough")
    ]

    var body: some ToolbarContent {
        let takesCommands = model.takesFormatting
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                // Inline Code is here, not a button: a `</>` button reads as Code Block.
                CommandMenuButtons(model: model, menus: menus, commands: EditorContextMenu.blockStyleCommands + [.inlineCode])
                Divider()
                CommandMenuButtons(model: model, menus: menus, commands: EditorContextMenu.listCommands)
            } label: {
                Label("Style", systemImage: "textformat")
            }
            .help("Style")
            // A toolbar menu's own name, without which VoiceOver reads its pulldown arrow's symbol.
            .accessibilityLabel("Style")
            .disabled(!takesCommands)
            ControlGroup {
                ForEach(Self.formats, id: \.command) { format in
                    Button {
                        format.command.sendToEditor()
                    } label: {
                        Label(format.command.title, systemImage: format.symbol)
                    }
                    .help(format.command.title)
                }
            }
            .disabled(!takesCommands)
            Menu {
                CommandMenuButtons(model: model, menus: menus, commands: EditorContextMenu.insertCommands)
            } label: {
                Label("Insert", systemImage: "text.badge.plus")
            }
            .help("Insert")
            .accessibilityLabel("Insert")
            .disabled(!takesCommands)
        }
    }
}

/// Share: the open note's share sheet (`WorkspaceWindowModel.shareOpenFile`).
struct ShareToolbarButton: ToolbarContent {
    let model: WorkspaceWindowModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                let anchor = SharingAnchor.clicked(by: NSApp.currentEvent)
                Task { await model.shareOpenFile(anchor: anchor) }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .help("Share")
            .accessibilityLabel("Share")
            .disabled(model.document?.session == nil || model.isPreparingShare)
        }
    }
}

/// A toolbar menu's items. While a menu is open (`MenuTracking`, read here so only the menus update), each asks the
/// editor with the keyboard whether it would act.
private struct CommandMenuButtons: View {
    let model: WorkspaceWindowModel
    let menus: MenuTracking
    let commands: [MenuCommand]

    var body: some View {
        let validatingIn = menus.isTracking ? model.hostWindow : nil
        ForEach(commands, id: \.self) { command in
            Button(command.title) {
                command.sendToEditor()
            }
            .menuShortcut(command)
            .disabled(validatingIn.map { !command.isValid(in: $0) } ?? false)
        }
    }
}
