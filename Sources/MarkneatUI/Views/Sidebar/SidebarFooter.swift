import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The iCloud Workspaces menu and the Open menu, under the sidebar.
package struct SidebarFooter: View {
    let model: WorkspaceWindowModel
    /// Shows Settings, which the footer has already turned to iCloud.
    let openSettings: () -> Void

    package init(model: WorkspaceWindowModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
    }

    package var body: some View {
        BottomBar {
            SidebarWorkspacesMenu(model: model)
            Spacer(minLength: 8)
            SidebarSyncStatus(model: model, openSettings: openSettings)
            SidebarOpenMenu(model: model)
        }
    }
}

/// Every iCloud workspace, with the window's checked, and the commands to add, rename, and delete them.
package struct WorkspacesMenuItems: View {
    let model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        let workspaces = model.iCloudWorkspaces
        ForEach(workspaces) { workspace in
            Toggle(workspace.name, isOn: Binding(
                get: { model.internalID == workspace.id },
                set: { _ in model.open(workspace) }
            ))
        }
        Divider()
        Button(MenuCommand.newICloudWorkspace.title) { model.sheet = .newICloudWorkspace }
        Button("Import Folder…") { Task { await model.importFolder() } }
            .disabled(model.showsFolderTransfer)
        if let id = model.internalID, let current = workspaces.first(where: { $0.id == id }) {
            Divider()
            Button("Rename “\(current.name)”…") { model.sheet = .renameICloudWorkspace(id) }
            Button("Export “\(current.name)”…") { Task { await model.exportWorkspace() } }
                .disabled(model.showsFolderTransfer)
            Button("Delete “\(current.name)”…") { model.confirmation = .deleteICloudWorkspace(id) }
                .disabled(workspaces.count < 2)
        }
    }
}

/// Open… and Open Recent.
package struct OpenMenuItems: View {
    let model: WorkspaceWindowModel

    package init(model: WorkspaceWindowModel) {
        self.model = model
    }

    package var body: some View {
        let recents = model.recentFolders
        Button(MenuCommand.open.title) { Task { await model.chooseAndOpen() } }
        Menu("Open Recent") {
            ForEach(recents, id: \.path) { folder in
                Button(folder.url.lastPathComponent) { model.openRecent(folder) }
            }
            Divider()
            Button("Clear Menu") { model.clearRecents() }
                .disabled(recents.isEmpty)
        }
    }
}

private struct SidebarWorkspacesMenu: View {
    let model: WorkspaceWindowModel

    var body: some View {
        Menu {
            WorkspacesMenuItems(model: model)
        } label: {
            Label(model.internalID == nil ? "iCloud Workspaces" : model.name, systemImage: "icloud")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .borderlessMenuStyle()
        .fixedSize()
        .help("Open, add, import, rename, export, or delete iCloud workspaces")
        .accessibilityLabel("iCloud Workspaces")
    }
}

private struct SidebarOpenMenu: View {
    let model: WorkspaceWindowModel

    var body: some View {
        Menu {
            OpenMenuItems(model: model)
        } label: {
            Image(systemName: "folder")
        }
        .borderlessMenuStyle()
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open a folder or Markdown files")
        .accessibilityLabel("Open")
    }
}

/// Where iCloud sync stands, in an iCloud workspace's window while sync is on or wants something; a click opens
/// Settings ▸ iCloud.
package struct SidebarSyncStatus: View {
    let model: WorkspaceWindowModel
    let openSettings: () -> Void

    package static func isShown(in model: WorkspaceWindowModel) -> Bool {
        let sync = model.services.iCloud
        return model.internalID != nil && sync.isAvailable && (sync.isOn || sync.needsAttention)
    }

    package var body: some View {
        let sync = model.services.iCloud
        if Self.isShown(in: model) {
            let description = Self.description(of: sync)
            Button {
                model.services.settingsWindow.show(.iCloud)
                openSettings()
            } label: {
                Self.image(for: sync)
            }
            .buttonStyle(.borderless)
            .tooltipOnly(description)
            .accessibilityLabel("iCloud Sync")
            .accessibilityValue(description)
        }
    }

    package static func symbol(for sync: ICloudSyncModel) -> String {
        if sync.showsAttention {
            return "exclamationmark.icloud"
        }
        switch sync.shownStatus {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .upToDate: return "checkmark.icloud"
        default: return "icloud.slash"
        }
    }

    static func isAtWork(_ sync: ICloudSyncModel) -> Bool {
        sync.showsActivity && !sync.showsAttention
    }

    /// Its symbol, turning while at work. Each symbol is its own view: one that replaced the arrows mid-turn would turn
    /// whole, for good.
    package static func image(for sync: ICloudSyncModel) -> some View {
        let symbol = symbol(for: sync)
        return Image(systemName: symbol)
            .symbolEffect(.rotate, isActive: isAtWork(sync))
            .id(symbol)
    }

    package static func description(of sync: ICloudSyncModel) -> String {
        if !sync.deletionsAwaitingConfirmation.isEmpty {
            return "A workspace was deleted on another device; open Settings to choose what happens here"
        }
        switch sync.shownStatus {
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
