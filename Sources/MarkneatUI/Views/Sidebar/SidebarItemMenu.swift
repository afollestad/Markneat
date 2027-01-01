import MarkneatKit
import SwiftUI

/// A sidebar item's commands, which each sidebar puts in its own context menu.
package struct SidebarItemMenu: View {
    let node: FileTreeNode
    /// Where New File and New Folder put things: the folder itself, or a file's folder; `nil` offers neither.
    let folder: String?
    let model: WorkspaceWindowModel

    package init(node: FileTreeNode, folder: String?, model: WorkspaceWindowModel) {
        self.node = node
        self.folder = folder
        self.model = model
    }

    /// Where the item is as a command is picked.
    private var path: String {
        model.followingNaming(node.relativePath)
    }

    package var body: some View {
        if model.isFileAlone {
            Button(MenuCommand.revealInFinder.title) { model.revealInFinder(path) }
            SidebarTransferMenu(path: node.relativePath, copying: true, model: model)
            lockNow
        } else {
            commands
        }
    }

    /// An iPhone has no menu bar for it.
    @ViewBuilder private var lockNow: some View {
        if model.isLocked(node.relativePath), model.services.notes.holdsKeys {
            LockNowItem(notes: model.services.notes)
        }
    }

    @ViewBuilder private var commands: some View {
        if let folder {
            SidebarCreateMenu(folder: folder, model: model)
            Divider()
        }
        Button(MenuCommand.rename.title) { model.beginRename(path) }
        if model.canReveal {
            Button(MenuCommand.revealInFinder.title) { model.revealInFinder(path) }
        }
        if node.kind == .markdown {
            Divider()
            SidebarPinButton(path: node.relativePath, model: model)
            Button("Tags…") { model.editTags(of: path) }
                .disabled(!model.canEditTags(of: node))
            if model.canChangeLock(of: node.relativePath) {
                Button(model.lockTitle(for: node.relativePath)) {
                    Task { await model.changeLock(of: path, fromRow: true) }
                }
            }
            lockNow
        }
        Divider()
        SidebarTransferMenu(path: node.relativePath, copying: false, model: model)
        SidebarTransferMenu(path: node.relativePath, copying: true, model: model)
        Divider()
        Button(model.trashTitle(for: node.relativePath)) { model.confirmMoveToTrash(path) }
    }
}

private struct SidebarPinButton: View {
    let path: String
    let model: WorkspaceWindowModel

    var body: some View {
        Button(model.pinTitle(for: path)) {
            let path = model.followingNaming(path)
            model.setPinned(!model.isPinned(path), path)
        }
    }
}

/// Move To or Copy To: this workspace's folders the sidebar has listed, then the other workspaces.
private struct SidebarTransferMenu: View {
    let path: String
    let copying: Bool
    let model: WorkspaceWindowModel

    var body: some View {
        let folders = model.folderDestinations(for: path, copying: copying)
        let workspaces = model.workspaceDestinations
        Menu(copying ? "Copy To" : "Move To") {
            if !folders.isEmpty {
                Section(model.name) {
                    ForEach(folders) { destination in
                        button(for: destination)
                    }
                }
            }
            if !workspaces.isEmpty {
                Section("Other Workspaces") {
                    ForEach(workspaces) { destination in
                        button(for: destination)
                    }
                }
            }
        }
        .disabled(folders.isEmpty && workspaces.isEmpty)
    }

    private func button(for destination: TransferDestination) -> some View {
        Button(destination.title) {
            Task { await model.transfer(model.followingNaming(path), to: destination.place, copying: copying) }
        }
    }
}
