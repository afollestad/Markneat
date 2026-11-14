import AppKit
import MarkneatKit
import SwiftUI

/// The iCloud Workspaces menu and the Open menu, under the sidebar.
struct SidebarFooter: View {
    let model: WorkspaceWindowModel

    var body: some View {
        // The divider sits in a stack of its own, which keeps it horizontal whatever stack holds the footer.
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                SidebarWorkspacesMenu(model: model)
                Spacer(minLength: 8)
                SidebarOpenMenu(model: model)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

/// Every iCloud workspace, with this window's checked, and the commands to add, rename, and delete them.
struct SidebarWorkspacesMenu: View {
    let model: WorkspaceWindowModel

    var body: some View {
        let workspaces = model.iCloudWorkspaces
        Menu {
            ForEach(workspaces) { workspace in
                Toggle(workspace.name, isOn: Binding(
                    get: { model.internalID == workspace.id },
                    set: { _ in model.open(workspace) }
                ))
            }
            Divider()
            Button(MenuCommand.newICloudWorkspace.title) { model.sheet = .newICloudWorkspace }
            Button("Import Folder…") { Task { await model.importFolder() } }
                .disabled(model.folderTransfer != nil)
            if let id = model.internalID, let current = workspaces.first(where: { $0.id == id }) {
                Divider()
                Button("Rename “\(current.name)”…") { model.sheet = .renameICloudWorkspace(id) }
                Button("Export “\(current.name)”…") { Task { await model.exportWorkspace() } }
                    .disabled(model.folderTransfer != nil)
                Button("Delete “\(current.name)”…") { model.confirmation = .deleteICloudWorkspace(id) }
                    .disabled(workspaces.count < 2)
            }
        } label: {
            Label(model.internalID == nil ? "iCloud Workspaces" : model.name, systemImage: "icloud")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Open, add, import, rename, export, or delete iCloud workspaces")
        .accessibilityLabel("iCloud Workspaces")
    }
}

/// Open… and Open Recent.
struct SidebarOpenMenu: View {
    let model: WorkspaceWindowModel

    var body: some View {
        let recents = model.recentFolders
        Menu {
            Button(MenuCommand.open.title) { Task { await model.chooseAndOpen() } }
            Menu("Open Recent") {
                ForEach(recents, id: \.path) { folder in
                    Button(folder.url.lastPathComponent) { model.openRecent(folder) }
                }
                Divider()
                Button("Clear Menu") { model.clearRecents() }
                    .disabled(recents.isEmpty)
            }
        } label: {
            Image(systemName: "folder")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open a folder or Markdown files")
        .accessibilityLabel("Open")
    }
}
