import SwiftUI

/// The formatting toolbar: the block style, the inline styles, a link, and Insert, each sent to the rendered view as its
/// menu item is (`MenuCommand.sendToEditor`). Clicking a toolbar item leaves the keyboard where it was, so the styles go
/// to the selection being formatted. Off while source mode, or nothing, shows.
struct FormattingToolbar: ToolbarContent {
    let model: WorkspaceWindowModel

    /// The inline styles' buttons and their symbols.
    private static let formats: [(command: MenuCommand, symbol: String)] = [
        (.bold, "bold"), (.italic, "italic"), (.underline, "underline"), (.strikethrough, "strikethrough"),
        (.inlineCode, "chevron.left.forwardslash.chevron.right")
    ]

    var body: some ToolbarContent {
        let isRendered = model.document?.session != nil && !model.showsSource
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                CommandMenuButtons(commands: EditorContextMenu.blockStyleCommands)
                Divider()
                CommandMenuButtons(commands: EditorContextMenu.listCommands)
            } label: {
                Label("Block Style", systemImage: "textformat")
            }
            .help("Block Style")
            // A toolbar menu's own name, without which VoiceOver reads its pulldown arrow's symbol.
            .accessibilityLabel("Block Style")
            .disabled(!isRendered)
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
            .disabled(!isRendered)
            Button {
                MenuCommand.link.sendToEditor()
            } label: {
                Label("Link", systemImage: "link")
            }
            .help("Link")
            .disabled(!isRendered)
            Menu {
                CommandMenuButtons(commands: EditorContextMenu.insertCommands)
            } label: {
                Label("Insert", systemImage: "plus")
            }
            .help("Insert")
            .accessibilityLabel("Insert")
            .disabled(!isRendered)
        }
    }
}

private struct CommandMenuButtons: View {
    let commands: [MenuCommand]

    var body: some View {
        ForEach(commands, id: \.self) { command in
            Button(command.title) {
                command.sendToEditor()
            }
        }
    }
}
