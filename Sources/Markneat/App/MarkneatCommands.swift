import AppKit
import MarkneatEditor
import MarkneatKit
import MarkneatUI
import SwiftUI

extension FocusedValues {
    /// The workspace window in front, which window-scoped commands act on.
    @Entry var workspaceWindow: WorkspaceWindowModel?
}

/// The menu bar, built from `MenuCommand`. It also hands the router SwiftUI's `openWindow`, which exists here before
/// any window does.
struct MarkneatCommands: Commands {
    let mac: MacServices
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.workspaceWindow) private var window

    private var services: AppServices {
        mac.services
    }

    var body: some Commands {
        // The menu bar is built as the app launches, before any window: the router needs `openWindow` from then on.
        // swiftlint:disable:next redundant_discardable_let - a result builder rejects `_ =`, an assignment.
        let _ = services.router.attach { [openWindow] workspace in openWindow(value: workspace) }
        CommandGroup(replacing: .appInfo) {
            Button(MenuCommand.about.title) { AboutPanel.show() }
            Button(MenuCommand.checkForUpdates.title) {
                mac.updates.checkFromMenu()
                openWindow(id: SettingsWindow.id)
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button(MenuCommand.settings.title) { openWindow(id: SettingsWindow.id) }
                .menuShortcut(.settings)
            Button(MenuCommand.makeDefaultMarkdownApp.title) {
                Task { await DefaultAppPrompt.ask(mac: mac) }
            }
        }
        CommandGroup(replacing: .newItem) {
            FileCreationCommands(services: services, window: window)
        }
        CommandGroup(after: .saveItem) {
            FileCommands(window: window)
        }
        CommandGroup(replacing: .printItem) {
            PrintCommands(window: window, printer: mac.printer)
        }
        CommandGroup(after: .pasteboard) {
            EditCommands(window: window, menus: mac.menuTracking)
            SpellingCommands(window: window, settings: services.settings)
        }
        // The Format menu macOS places after Edit, with only Markneat's items in it: no Font or Text submenus, whose
        // styling the model can't hold.
        TextFormattingCommands()
        CommandGroup(replacing: .textFormatting) {
            FormatCommands(window: window, menus: mac.menuTracking)
        }
        CommandMenu("Insert") {
            InsertCommands(window: window, menus: mac.menuTracking)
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
            Button(MenuCommand.zoomIn.title) { services.settings.zoomIn() }
                .menuShortcut(.zoomIn)
            Button(MenuCommand.zoomOut.title) { services.settings.zoomOut() }
                .menuShortcut(.zoomOut)
            Button(MenuCommand.actualSize.title) { services.settings.resetZoom() }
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
        Button(window?.trashTitle(for: window?.selectedPath) ?? MenuCommand.moveToTrash.title) {
            if let path = window?.selectedPath {
                window?.confirmMoveToTrash(path)
            }
        }
        .disabled(window?.selectedPath == nil)
        .help(MenuCommand.moveToTrash.viewHandledKey ?? "")
    }

    private func save() async {
        await window?.saveOpenFile()
    }
}

/// Edit ▸ Spelling and Grammar: the spelling panel and the next misspelling in the open file, which go down the
/// responder chain as AppKit's own items do, on while either mode of a file that can change has the keyboard; and the
/// settings both modes check text by, as the Settings window's Editing page has them.
private struct SpellingCommands: View {
    let window: WorkspaceWindowModel?
    let settings: SettingsStore

    var body: some View {
        // Read here, so the items follow the settings however they change (Settings, a context menu, another Mac).
        let checksSpelling = settings.settings.checksSpelling
        let checksGrammar = settings.settings.checksGrammar
        let checksFile = (window?.keyboard == .rendered || window?.keyboard == .source) && window?.document?.session?.isEditable == true
        Menu("Spelling and Grammar") {
            Button(MenuCommand.showSpellingAndGrammar.title) {
                NSApp.sendAction(#selector(NSText.showGuessPanel(_:)), to: nil, from: nil)
            }
            .menuShortcut(.showSpellingAndGrammar)
            .disabled(!checksFile)
            Button(MenuCommand.checkDocumentNow.title) {
                NSApp.sendAction(#selector(NSText.checkSpelling(_:)), to: nil, from: nil)
            }
            .menuShortcut(.checkDocumentNow)
            .disabled(!checksFile)
            Divider()
            Toggle(MenuCommand.checkSpellingWhileTyping.title, isOn: Binding(
                get: { checksSpelling },
                set: { value in settings.update { $0.checksSpelling = value } }
            ))
            Toggle(MenuCommand.checkGrammarWithSpelling.title, isOn: Binding(
                get: { checksGrammar },
                set: { value in settings.update { $0.checksGrammar = value } }
            ))
        }
    }
}

/// The Edit items SwiftUI's menu lacks: Paste and Match Style, the rendered view's block commands, and Find. Each goes
/// down the responder chain as AppKit's own items do, so whichever editor has the keyboard answers it; the rendered
/// view's are on only while it has the keyboard (`WorkspaceWindowModel.takes(_:)`), and Find's while an editor or its
/// find bar does.
private struct EditCommands: View {
    let window: WorkspaceWindowModel?
    /// Whether a menu is open, when the items the rendered view validates ask it. Read here, not by the menu bar's
    /// body, so only these items update as menus open and close.
    let menus: MenuTracking

    var body: some View {
        let hasDocument = window?.document?.session != nil
        let validatingIn = menus.isTracking ? window?.hostWindow : nil
        let selectBlock = #selector(MarkdownEditorActions.selectBlock(_:))
        Button(MenuCommand.pasteAndMatchStyle.title) {
            NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
        }
        .menuShortcut(.pasteAndMatchStyle)
        .disabled(!hasDocument)
        Divider()
        Button(MenuCommand.selectBlock.title) {
            NSApp.sendAction(selectBlock, to: nil, from: nil)
        }
        .disabled(window?.takes(.selectBlock) != true || validatingIn?.validates(selectBlock, tag: 0) == false)
        .help(MenuCommand.selectBlock.viewHandledKey ?? "")
        Button(MenuCommand.duplicate.title) {
            NSApp.sendAction(#selector(MarkdownEditorActions.duplicate(_:)), to: nil, from: nil)
        }
        .menuShortcut(.duplicate)
        .disabled(window?.takes(.duplicate) != true || window?.document?.hasBlockSelection != true)
        Divider()
        Menu("Find") {
            ForEach([MenuCommand.find, .findAndReplace, .findNext, .findPrevious, .useSelectionForFind], id: \.self) { command in
                Button(command.title) {
                    if let action = command.finderAction {
                        NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: FinderActionSender(action))
                    }
                }
                .menuShortcut(command)
                .disabled(window?.keyboard == nil)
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
    let printer: MacPrinter

    var body: some View {
        // Only the whole file: while a large one's start shows, there's no document to export or print yet.
        let hasDocument = window?.document?.session?.phase == .ready
        let isCopyingFolder = window?.showsFolderTransfer == true
        Button(MenuCommand.importFolder.title) { Task { await window?.importFolder() } }
            .disabled(window == nil || isCopyingFolder)
        Button(MenuCommand.exportWorkspace.title) { Task { await window?.exportWorkspace() } }
            .disabled(window?.internalID == nil || isCopyingFolder)
        Divider()
        Button(MenuCommand.exportHTML.title) { Task { await window?.exportHTML() } }
            .disabled(!hasDocument)
        // One print or PDF at a time; Export as HTML… runs beside one.
        let isPrinting = window?.isPrinting == true
        Button(MenuCommand.exportPDF.title) { Task { await window?.exportPDF() } }
            .disabled(!hasDocument || isPrinting)
        Divider()
        Button(MenuCommand.pageSetup.title) { Task { await printer.pageSetup(in: window?.hostWindow) } }
            .menuShortcut(.pageSetup)
            .disabled(window == nil)
        Button(MenuCommand.printDocument.title) { Task { await window?.printDocument() } }
            .menuShortcut(.printDocument)
            .disabled(!hasDocument || isPrinting)
    }
}

/// The Format menu: inline styles, block styles and lists, list items in and out a level, blocks moved past their
/// neighbors, the caret out of a code block, and a table's rows, columns, and alignment. Each goes to the editor with
/// the keyboard (`MenuCommand.sendToEditor`), on while it takes the command (`WorkspaceWindowModel.takes(_:)`); as the
/// menu opens, only those it would act on.
private struct FormatCommands: View {
    let window: WorkspaceWindowModel?
    /// Whether a menu is open, when the items ask the editor whether they'd act (as `EditCommands`'s do).
    let menus: MenuTracking

    var body: some View {
        let validatingIn = menus.isTracking ? window?.hostWindow : nil
        Group {
            EditorCommandButtons(window: window, commands: [.bold, .italic, .underline, .strikethrough, .inlineCode], validatingIn: validatingIn)
            Divider()
            Menu("Block Style") {
                EditorCommandButtons(window: window, commands: EditorContextMenu.blockStyleCommands, validatingIn: validatingIn)
            }
            EditorCommandButtons(window: window, commands: EditorContextMenu.listCommands, validatingIn: validatingIn)
            Divider()
            EditorCommandButtons(window: window, commands: [.indent, .outdent], validatingIn: validatingIn)
            Divider()
            EditorCommandButtons(window: window, commands: [.moveBlockUp, .moveBlockDown], validatingIn: validatingIn)
            Divider()
            EditorCommandButtons(window: window, commands: [.exitCodeBlock], validatingIn: validatingIn)
            Menu("Table") {
                ForEach(EditorContextMenu.tableCommands.indices, id: \.self) { group in
                    if group > 0 {
                        Divider()
                    }
                    ForEach(EditorContextMenu.tableCommands[group], id: \.self) { command in
                        Button(command.title) {
                            command.sendToEditor()
                        }
                        .disabled(validatingIn.map { !command.isValid(in: $0) } ?? false)
                    }
                }
            }
            .disabled(window?.takesRenderedCommands != true)
        }
        .disabled(window?.takesEditorCommands != true)
    }
}

/// The Insert menu: links and the blocks the editors make at the caret, enabled as Format's items are.
private struct InsertCommands: View {
    let window: WorkspaceWindowModel?
    let menus: MenuTracking

    var body: some View {
        let validatingIn = menus.isTracking ? window?.hostWindow : nil
        Group {
            EditorCommandButtons(window: window, commands: [.link, .insertImage], validatingIn: validatingIn)
            Divider()
            EditorCommandButtons(
                window: window,
                commands: [
                    .insertTable, .insertDivider, .insertCodeBlock, .insertTaskList, .insertQuote, .insertFrontMatter, .insertTags, .insertFootnote
                ],
                validatingIn: validatingIn
            )
        }
        .disabled(window?.takesEditorCommands != true)
    }
}

private struct EditorCommandButtons: View {
    let window: WorkspaceWindowModel?
    let commands: [MenuCommand]
    /// The window whose editor says which commands would act, while a menu opens; `nil` leaves them all on.
    let validatingIn: NSWindow?

    var body: some View {
        ForEach(commands, id: \.self) { command in
            Button(command.title) {
                command.sendToEditor()
            }
            .menuShortcut(command)
            .disabled(window?.takes(command) != true || validatingIn.map { !command.isValid(in: $0) } ?? false)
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
