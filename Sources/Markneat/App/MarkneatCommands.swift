import AppKit
import MarkneatEditor
import MarkneatKit
import SwiftUI

extension FocusedValues {
    /// The workspace window in front, which window-scoped commands act on.
    @Entry var workspaceWindow: WorkspaceWindowModel?
}

/// The menu bar, built from `MenuCommand`. It also hands the router SwiftUI's `openWindow`, which exists here before
/// any window does.
struct MarkneatCommands: Commands {
    let services: AppServices
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.workspaceWindow) private var window

    var body: some Commands {
        // The menu bar is built as the app launches, before any window: the router needs `openWindow` from then on.
        // swiftlint:disable:next redundant_discardable_let - a result builder rejects `_ =`, an assignment.
        let _ = services.router.attach { [openWindow] workspace in openWindow(value: workspace) }
        CommandGroup(replacing: .appInfo) {
            Button(MenuCommand.about.title) { AboutPanel.show() }
            Button(MenuCommand.checkForUpdates.title) {
                services.settingsWindow.checkForUpdates()
                openWindow(id: SettingsWindow.id)
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button(MenuCommand.settings.title) { openWindow(id: SettingsWindow.id) }
                .menuShortcut(.settings)
            Button(MenuCommand.makeDefaultMarkdownApp.title) {
                Task { await DefaultAppPrompt.ask(services: services) }
            }
        }
        CommandGroup(replacing: .newItem) {
            FileCreationCommands(services: services, window: window)
        }
        CommandGroup(after: .saveItem) {
            FileCommands(window: window)
        }
        CommandGroup(replacing: .printItem) {
            PrintCommands(window: window)
        }
        CommandGroup(after: .pasteboard) {
            EditCommands(window: window)
        }
        // The Format menu macOS places after Edit, with only Markneat's items in it: no Font or Text submenus, whose
        // styling the model can't hold.
        TextFormattingCommands()
        CommandGroup(replacing: .textFormatting) {
            FormatCommands(window: window)
        }
        CommandMenu("Insert") {
            InsertCommands(window: window)
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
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
            Divider()
            Button(MenuCommand.zoomIn.title) { services.settings.update { $0.textSize += 1 } }
                .menuShortcut(.zoomIn)
            Button(MenuCommand.zoomOut.title) { services.settings.update { $0.textSize -= 1 } }
                .menuShortcut(.zoomOut)
            Button(MenuCommand.actualSize.title) { services.settings.update { $0.textSize = AppSettings.defaultTextSize } }
                .menuShortcut(.actualSize)
            Toggle(MenuCommand.showAllFiles.title, isOn: Binding(
                get: { services.settings.settings.showsAllFiles },
                set: { value in services.settings.update { $0.showsAllFiles = value } }
            ))
        }
        CommandGroup(replacing: .help) {
            ForEach([MenuCommand.website, .gitHub, .reportIssue], id: \.self) { command in
                Button(command.title) {
                    if let url = command.url {
                        services.system.openExternally(url)
                    }
                }
            }
        }
    }
}

private struct FileCreationCommands: View {
    let services: AppServices
    let window: WorkspaceWindowModel?

    var body: some View {
        Button(MenuCommand.newFile.title) { Task { await window?.newFile() } }
            .menuShortcut(.newFile)
            .disabled(window?.root == nil)
        Button(MenuCommand.newFolder.title) { Task { await window?.newFolder() } }
            .menuShortcut(.newFolder)
            .disabled(window?.root == nil)
        Button(MenuCommand.newICloudWorkspace.title) { newICloudWorkspace() }
        Divider()
        Button(MenuCommand.open.title) { Task { await services.router.chooseAndOpen() } }
            .menuShortcut(.open)
        Button(MenuCommand.quickOpen.title) { window?.showQuickOpen() }
            .menuShortcut(.quickOpen)
            .disabled(window?.root == nil)
        Menu("Open Recent") {
            ForEach(services.recents.folders, id: \.path) { folder in
                Button(folder.url.lastPathComponent) { services.router.open(folder) }
            }
            Divider()
            Button("Clear Menu") { services.recents.clear() }
                .disabled(services.recents.folders.isEmpty)
        }
        Menu("Open iCloud Workspace") {
            ForEach(services.workspaces.workspaces) { workspace in
                if workspace.id == services.workspaces.lastUsedID {
                    Button(workspace.name) { services.router.open(workspace) }
                        .menuShortcut(.openLastICloudWorkspace)
                } else {
                    Button(workspace.name) { services.router.open(workspace) }
                }
            }
        }
    }

    /// Asks for the name in the front window, opening the last-used workspace first when none is open.
    private func newICloudWorkspace() {
        if let window {
            window.sheet = .newICloudWorkspace
        } else {
            services.router.openLastICloudWorkspace()
        }
    }
}

private struct FileCommands: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        let session = window?.document?.session
        Button(MenuCommand.save.title) { Task { await save() } }
            .menuShortcut(.save)
            .disabled(session == nil)
        Divider()
        Button(MenuCommand.rename.title) {
            if let path = window?.selectedPath {
                window?.beginRename(path)
            }
        }
        .disabled(window?.selectedPath == nil)
        .help(MenuCommand.rename.viewHandledKey ?? "")
        Button(MenuCommand.revealInFinder.title) {
            if let path = window?.selectedPath ?? window?.openFile {
                window?.revealInFinder(path)
            }
        }
        .disabled(window?.selectedPath == nil && window?.openFile == nil)
        Button(MenuCommand.moveToTrash.title) {
            if let path = window?.selectedPath {
                Task { await window?.moveToTrash(path) }
            }
        }
        .disabled(window?.selectedPath == nil)
        .help(MenuCommand.moveToTrash.viewHandledKey ?? "")
    }

    private func save() async {
        await window?.saveOpenFile()
    }
}

/// The Edit items SwiftUI's menu lacks: Paste and Match Style, the rendered view's block commands, and Find. Each goes
/// down the responder chain as AppKit's own items do, so whichever editor has the keyboard answers it.
private struct EditCommands: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        let hasDocument = window?.document?.session != nil
        let isRendered = hasDocument && window?.showsSource == false
        Button(MenuCommand.pasteAndMatchStyle.title) {
            NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
        }
        .menuShortcut(.pasteAndMatchStyle)
        .disabled(!hasDocument)
        Divider()
        Button(MenuCommand.selectBlock.title) {
            NSApp.sendAction(#selector(MarkdownEditorActions.selectBlock(_:)), to: nil, from: nil)
        }
        .disabled(!isRendered)
        .help(MenuCommand.selectBlock.viewHandledKey ?? "")
        Button(MenuCommand.duplicate.title) {
            NSApp.sendAction(#selector(MarkdownEditorActions.duplicate(_:)), to: nil, from: nil)
        }
        .menuShortcut(.duplicate)
        .disabled(!isRendered || window?.document?.hasBlockSelection != true)
        Divider()
        Menu("Find") {
            ForEach([MenuCommand.find, .findAndReplace, .findNext, .findPrevious, .useSelectionForFind], id: \.self) { command in
                Button(command.title) {
                    if let action = command.finderAction {
                        NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: FinderActionSender(action))
                    }
                }
                .menuShortcut(command)
                .disabled(!hasDocument)
            }
            Divider()
            Button(MenuCommand.findInWorkspace.title) { window?.findInWorkspace() }
                .menuShortcut(.findInWorkspace)
                .disabled(window?.root == nil)
        }
    }
}

/// Notes copied in and out, and the open file exported and printed: File ▸ Import Folder into iCloud Workspace…, Export
/// Workspace…, Export as HTML…, Export as PDF…, Page Setup…, and Print….
private struct PrintCommands: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        // Only the whole file: while a large one's start shows, there's no document to export or print yet.
        let hasDocument = window?.document?.session?.phase == .ready
        let isCopyingFolder = window?.folderTransfer != nil
        Button(MenuCommand.importFolder.title) { Task { await window?.importFolder() } }
            .disabled(window == nil || isCopyingFolder)
        Button(MenuCommand.exportWorkspace.title) { Task { await window?.exportWorkspace() } }
            .disabled(window?.internalID == nil || isCopyingFolder)
        Divider()
        Button(MenuCommand.exportHTML.title) { Task { await window?.exportHTML() } }
            .disabled(!hasDocument)
        Button(MenuCommand.exportPDF.title) { Task { await window?.exportPDF() } }
            .disabled(!hasDocument)
        Divider()
        Button(MenuCommand.pageSetup.title) { Task { await window?.pageSetup() } }
            .menuShortcut(.pageSetup)
            .disabled(window == nil)
        Button(MenuCommand.printDocument.title) { Task { await window?.printDocument() } }
            .menuShortcut(.printDocument)
            .disabled(!hasDocument)
    }
}

/// The Format menu: inline styles, block styles and lists, list items in and out a level, blocks moved past their
/// neighbors, the caret out of a code block, and a table's rows, columns, and alignment. Each goes to the rendered view (`MenuCommand.sendToEditor`).
private struct FormatCommands: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        let isRendered = window?.document?.session != nil && window?.showsSource == false
        Group {
            EditorCommandButtons(commands: [.bold, .italic, .underline, .strikethrough, .inlineCode])
            Divider()
            Menu("Block Style") {
                EditorCommandButtons(commands: EditorContextMenu.blockStyleCommands)
            }
            EditorCommandButtons(commands: EditorContextMenu.listCommands)
            Divider()
            EditorCommandButtons(commands: [.indent, .outdent])
            Divider()
            EditorCommandButtons(commands: [.moveBlockUp, .moveBlockDown])
            Divider()
            EditorCommandButtons(commands: [.exitCodeBlock])
            Menu("Table") {
                ForEach(EditorContextMenu.tableCommands.indices, id: \.self) { group in
                    if group > 0 {
                        Divider()
                    }
                    ForEach(EditorContextMenu.tableCommands[group], id: \.self) { command in
                        Button(command.title) {
                            command.sendToEditor()
                        }
                    }
                }
            }
        }
        .disabled(!isRendered)
    }
}

/// The Insert menu: links and the blocks the rendered view makes at the caret.
private struct InsertCommands: View {
    let window: WorkspaceWindowModel?

    var body: some View {
        let isRendered = window?.document?.session != nil && window?.showsSource == false
        Group {
            EditorCommandButtons(commands: [.link, .insertImage])
            Divider()
            EditorCommandButtons(commands: [.insertTable, .insertDivider, .insertCodeBlock, .insertTaskList, .insertQuote, .insertFrontMatter])
        }
        .disabled(!isRendered)
    }
}

private struct EditorCommandButtons: View {
    let commands: [MenuCommand]

    var body: some View {
        ForEach(commands, id: \.self) { command in
            Button(command.title) {
                command.sendToEditor()
            }
            .menuShortcut(command)
        }
    }
}

/// A Find command's sender: AppKit's find handlers read the action from the sender's tag, as from their own menu items.
private final class FinderActionSender: NSObject {
    @objc let tag: Int

    init(_ action: NSTextFinder.Action) {
        tag = action.rawValue
    }
}
