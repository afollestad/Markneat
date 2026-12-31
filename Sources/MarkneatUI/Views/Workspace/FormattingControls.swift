import MarkneatKit
import SwiftUI

extension FocusedValues {
    /// The workspace window in front, which window-scoped commands act on.
    @Entry package var workspaceWindow: WorkspaceWindowModel?
}

/// How the Format and Insert controls reach the editor with the keyboard: `send` a command there, and, while a menu is
/// open, say which would act (`validator`, nil leaving them all on). The validator is read in each menu's body, so only
/// the menus update as they open and close.
package struct EditorCommandRoute {
    let send: @MainActor (MenuCommand) -> Void
    let validator: @MainActor () -> ((MenuCommand) -> Bool)?

    package init(send: @escaping @MainActor (MenuCommand) -> Void, validator: @escaping @MainActor () -> ((MenuCommand) -> Bool)?) {
        self.send = send
        self.validator = validator
    }
}

/// The toolbar's formatting. Clicking an item leaves the keyboard where it was, so the styles go to the selection being
/// formatted.
package struct FormattingToolbar: ToolbarContent {
    let model: WorkspaceWindowModel
    let route: EditorCommandRoute
    let placement: ToolbarItemPlacement
    let compact: Bool

    /// `compact` puts it all in one Format menu; re-measure `WorkspaceWindow.fitsFullToolbar` when the full one's width changes.
    package init(
        model: WorkspaceWindowModel,
        route: EditorCommandRoute,
        placement: ToolbarItemPlacement = .primaryAction,
        compact: Bool = false
    ) {
        self.model = model
        self.route = route
        self.placement = placement
        self.compact = compact
    }

    package var body: some ToolbarContent {
        let takesCommands = model.takesFormatting
        ToolbarItemGroup(placement: placement) {
            if compact {
                Menu {
                    Group {
                        StyleMenu(model: model, route: route)
                        Divider()
                        EditorCommandButtons(window: model, commands: InlineFormatButtons.formats, route: route)
                        Divider()
                        InsertMenu(model: model, route: route)
                    }
                    .labelStyle(.titleAndIcon)
                } label: {
                    Label("Format", systemImage: "bold.italic.underline")
                }
                .menuOrder(.fixed)
                .tooltipOnly("Format")
                .accessibilityLabel("Format")
                .disabled(!takesCommands)
            } else {
                StyleMenu(model: model, route: route)
                    .disabled(!takesCommands)
                ControlGroup {
                    InlineFormatButtons(route: route)
                } label: {
                    // What the group shows folded into a menu, as a narrow window's toolbar does.
                    Label("Format", systemImage: "bold.italic.underline")
                }
                .disabled(!takesCommands)
                InsertMenu(model: model, route: route)
                    .disabled(!takesCommands)
            }
        }
    }
}

/// The block styles and lists, Inline Code among them: a `</>` button would read as Code Block.
package struct StyleMenu: View {
    let model: WorkspaceWindowModel
    let route: EditorCommandRoute

    package init(model: WorkspaceWindowModel, route: EditorCommandRoute) {
        self.model = model
        self.route = route
    }

    package var body: some View {
        Menu {
            EditorCommandButtons(window: model, commands: MenuCommand.blockStyleCommands + [.inlineCode], route: route)
            Divider()
            EditorCommandButtons(window: model, commands: MenuCommand.listCommands, route: route)
            Divider()
            EditorCommandButtons(window: model, commands: MenuCommand.nestingCommands, route: route)
        } label: {
            Label("Style", systemImage: MenuCommand.blockStyleSymbol)
        }
        // As listed, not reversed for a menu opening upward from the keyboard bar.
        .menuOrder(.fixed)
        .tooltipOnly("Style")
        // A toolbar menu's own name, without which VoiceOver reads its pulldown arrow's symbol.
        .accessibilityLabel("Style")
    }
}

package struct InsertMenu: View {
    let model: WorkspaceWindowModel
    let route: EditorCommandRoute

    package init(model: WorkspaceWindowModel, route: EditorCommandRoute) {
        self.model = model
        self.route = route
    }

    package var body: some View {
        Menu {
            EditorCommandButtons(window: model, commands: MenuCommand.insertCommands, route: route)
        } label: {
            Label("Insert", systemImage: MenuCommand.insertSymbol)
        }
        .menuOrder(.fixed)
        .tooltipOnly("Insert")
        .accessibilityLabel("Insert")
    }
}

package struct InlineFormatButtons: View {
    let route: EditorCommandRoute

    package init(route: EditorCommandRoute) {
        self.route = route
    }

    static let formats: [MenuCommand] = [.bold, .italic, .underline, .strikethrough]

    package var body: some View {
        ForEach(Self.formats, id: \.self) { command in
            Button {
                route.send(command)
            } label: {
                Label(command.title, systemImage: command.symbol ?? "")
            }
            .tooltipOnly(command.title)
        }
    }
}

/// The menu bar's Format menu. Each item goes to the editor with the keyboard, on while it takes the command
/// (`WorkspaceWindowModel.takes(_:)`).
package struct FormatMenuItems<Extra: View>: View {
    let window: WorkspaceWindowModel?
    let route: EditorCommandRoute
    let extra: Extra

    package init(window: WorkspaceWindowModel?, route: EditorCommandRoute, @ViewBuilder extra: () -> Extra) {
        self.window = window
        self.route = route
        self.extra = extra()
    }

    package var body: some View {
        Group {
            EditorCommandButtons(window: window, commands: [.bold, .italic, .underline, .strikethrough, .inlineCode], route: route)
            Divider()
            Menu("Block Style", systemImage: MenuCommand.blockStyleSymbol) {
                EditorCommandButtons(window: window, commands: MenuCommand.blockStyleCommands, route: route)
            }
            EditorCommandButtons(window: window, commands: MenuCommand.listCommands, route: route)
            Divider()
            EditorCommandButtons(window: window, commands: MenuCommand.nestingCommands, route: route)
            Divider()
            EditorCommandButtons(window: window, commands: [.moveBlockUp, .moveBlockDown], route: route)
            Divider()
            EditorCommandButtons(window: window, commands: [.exitCodeBlock], route: route)
            extra
        }
        .labelStyle(.titleAndIcon)
        .disabled(window?.takesEditorCommands != true)
    }
}

package struct InsertMenuItems: View {
    let window: WorkspaceWindowModel?
    let route: EditorCommandRoute

    private static let mediaCommands: [MenuCommand] = [.link, .insertImage, .insertSketch]

    package init(window: WorkspaceWindowModel?, route: EditorCommandRoute) {
        self.window = window
        self.route = route
    }

    package var body: some View {
        Group {
            EditorCommandButtons(window: window, commands: Self.mediaCommands, route: route)
            Divider()
            EditorCommandButtons(window: window, commands: MenuCommand.insertCommands.filter { !Self.mediaCommands.contains($0) }, route: route)
        }
        .disabled(window?.takesEditorCommands != true)
    }
}

/// A Table menu's items, sent to the rendered view with the keyboard; `isValid` turns off those it wouldn't act on.
package struct TableMenuItems: View {
    let send: @MainActor (TableCommand) -> Void
    let isValid: @MainActor (TableCommand) -> Bool

    package init(send: @escaping @MainActor (TableCommand) -> Void, isValid: @escaping @MainActor (TableCommand) -> Bool = { _ in true }) {
        self.send = send
        self.isValid = isValid
    }

    package var body: some View {
        ForEach(TableCommand.menuGroups.indices, id: \.self) { group in
            if group > 0 {
                Divider()
            }
            ForEach(TableCommand.menuGroups[group], id: \.self) { command in
                Button(command.title, systemImage: command.symbolName) {
                    send(command)
                }
                .disabled(!isValid(command))
            }
        }
        .labelStyle(.titleAndIcon)
    }
}

package struct ViewToggleMenuItems: View {
    let window: WorkspaceWindowModel?

    package init(window: WorkspaceWindowModel?) {
        self.window = window
    }

    package var body: some View {
        Button((window?.showsSource == true ? MenuCommand.toggleSource.alternateTitle : nil) ?? MenuCommand.toggleSource.title) {
            Task { await window?.toggleSource() }
        }
        .menuShortcut(.toggleSource)
        .disabled(window?.document == nil)
        Button((window?.showsOutline == true ? MenuCommand.toggleOutline.alternateTitle : nil) ?? MenuCommand.toggleOutline.title) {
            window?.toggleOutline()
        }
        .menuShortcut(.toggleOutline)
        .disabled(window == nil)
    }
}

private struct EditorCommandButtons: View {
    let window: WorkspaceWindowModel?
    let commands: [MenuCommand]
    let route: EditorCommandRoute

    var body: some View {
        let isValid = route.validator()
        ForEach(commands, id: \.self) { command in
            Button {
                route.send(command)
            } label: {
                if let symbol = command.symbol {
                    Label(command.itemTitle, systemImage: symbol)
                } else {
                    Text(command.itemTitle)
                }
            }
            .menuShortcut(command)
            .disabled(window?.takes(command) != true || isValid.map { !$0(command) } ?? false)
        }
        // A Mac menu shows only a label's title otherwise.
        .labelStyle(.titleAndIcon)
    }
}
