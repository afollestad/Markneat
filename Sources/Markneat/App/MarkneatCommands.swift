import AppKit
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
        }
        CommandGroup(replacing: .newItem) {
            FileCreationCommands(services: services, window: window)
        }
        CommandGroup(after: .saveItem) {
            FileCommands(window: window)
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button((window?.isShowingSource == true ? MenuCommand.toggleSource.alternateTitle : nil) ?? MenuCommand.toggleSource.title) {
                Task { await window?.toggleSource() }
            }
            .menuShortcut(.toggleSource)
            .disabled(window?.document == nil)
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
