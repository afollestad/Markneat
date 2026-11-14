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
                SidebarSyncStatus(model: model)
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

/// Where iCloud sync stands, in an iCloud workspace's window while sync is on or wants something; a click opens
/// Settings ▸ iCloud.
struct SidebarSyncStatus: View {
    let model: WorkspaceWindowModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let sync = model.services.iCloud
        if model.internalID != nil, sync.isAvailable, sync.isOn || sync.needsAttention {
            let description = Self.description(of: sync)
            Button {
                model.services.settingsWindow.show(.iCloud)
                openWindow(id: SettingsWindow.id)
            } label: {
                Image(systemName: Self.symbol(for: sync))
            }
            .buttonStyle(.borderless)
            .help(description)
            .accessibilityLabel("iCloud Sync")
            .accessibilityValue(description)
        }
    }

    static func symbol(for sync: ICloudSyncModel) -> String {
        if sync.needsAttention {
            return "exclamationmark.icloud"
        }
        switch sync.status {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .upToDate: return "checkmark.icloud"
        default: return "icloud.slash"
        }
    }

    static func description(of sync: ICloudSyncModel) -> String {
        if !sync.deletionsAwaitingConfirmation.isEmpty {
            return "A workspace was deleted on another Mac; open Settings to choose what happens here"
        }
        switch sync.status {
        case .syncing: return "Syncing with iCloud"
        case .upToDate: return "Up to date with iCloud"
        case .signedOut: return "Sign in to iCloud to sync"
        case .accountChanged: return "Paused: a different iCloud account is signed in"
        case .stopped: return "iCloud sync turned off; open Settings for why"
        case .failed: return "iCloud sync needs attention; open Settings for details"
        case .off, .unavailable: return "iCloud sync is off"
        }
    }
}
