import SwiftUI

/// The formatting toolbar: the block style, the inline styles, a link, and Insert, each sent to the rendered view as its
/// menu item is (`MenuCommand.sendToEditor`). Clicking a toolbar item leaves the keyboard where it was, so the styles go
/// to the selection being formatted. On only while the rendered view has the keyboard over a file it can change
/// (`WorkspaceWindowModel.takesFormatting`); its menus, as they open, offer only what the view would act on.
struct FormattingToolbar: ToolbarContent {
    let model: WorkspaceWindowModel

    /// The inline styles' buttons and their symbols.
    private static let formats: [(command: MenuCommand, symbol: String)] = [
        (.bold, "bold"), (.italic, "italic"), (.underline, "underline"), (.strikethrough, "strikethrough"),
        (.inlineCode, "chevron.left.forwardslash.chevron.right")
    ]

    var body: some ToolbarContent {
        let takesCommands = model.takesFormatting
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                CommandMenuButtons(model: model, commands: EditorContextMenu.blockStyleCommands)
                Divider()
                CommandMenuButtons(model: model, commands: EditorContextMenu.listCommands)
            } label: {
                Label("Block Style", systemImage: "textformat")
            }
            .help("Block Style")
            // A toolbar menu's own name, without which VoiceOver reads its pulldown arrow's symbol.
            .accessibilityLabel("Block Style")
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
            Button {
                MenuCommand.link.sendToEditor()
            } label: {
                Label("Link", systemImage: "link")
            }
            .help("Link")
            .disabled(!takesCommands)
            Menu {
                CommandMenuButtons(model: model, commands: EditorContextMenu.insertCommands)
            } label: {
                Label("Insert", systemImage: "plus")
            }
            .help("Insert")
            .accessibilityLabel("Insert")
            .disabled(!takesCommands)
        }
    }
}

/// A toolbar menu's items. While a menu is open (`MenuTracking`, read here so only the menus update), each asks the
/// window's rendered view whether it would act.
private struct CommandMenuButtons: View {
    let model: WorkspaceWindowModel
    let commands: [MenuCommand]

    var body: some View {
        let validatingIn = model.services.menuTracking.isTracking ? model.hostWindow : nil
        ForEach(commands, id: \.self) { command in
            Button(command.title) {
                command.sendToEditor()
            }
            .disabled(validatingIn.map { !command.isValid(in: $0) } ?? false)
        }
    }
}
