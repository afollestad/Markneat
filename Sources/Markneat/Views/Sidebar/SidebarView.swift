import AppKit
import MarkneatKit
import SwiftUI

/// The workspace's folders and Markdown files, with the iCloud workspaces and Open menus in its footer. Selection,
/// expansion, and every file command route through `WorkspaceWindowModel`.
struct SidebarView: View {
    let model: WorkspaceWindowModel

    var body: some View {
        List(selection: Binding(get: { model.selectedPath }, set: { model.select($0) })) {
            SidebarFolderContents(folder: "", depth: 0, model: model)
        }
        .listStyle(.sidebar)
        .contextMenu {
            SidebarCreateMenu(folder: "", model: model)
        }
        .overlay {
            SidebarEmptyStates(model: model)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter(model: model)
        }
    }
}

/// A folder's rows, each followed by its own children while it's open.
struct SidebarFolderContents: View {
    let folder: String
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.children(of: folder)) { node in
            SidebarNodeRow(node: node, depth: depth, model: model)
        }
    }
}

/// New File and New Folder, in `folder`.
struct SidebarCreateMenu: View {
    let folder: String
    let model: WorkspaceWindowModel

    var body: some View {
        Button(MenuCommand.newFile.title) { Task { await model.newFile(in: folder) } }
        Button(MenuCommand.newFolder.title) { Task { await model.newFolder(in: folder) } }
    }
}

private struct SidebarEmptyStates: View {
    let model: WorkspaceWindowModel

    var body: some View {
        if model.root == nil {
            CompactEmptyState(
                systemImage: "questionmark.folder",
                title: "Folder Not Found",
                message: "This workspace's folder was moved or deleted."
            ) {
                Button(MenuCommand.open.title) { Task { await model.chooseAndOpen() } }
            }
        } else if model.rootUnreadable {
            CompactEmptyState(
                systemImage: "lock.trianglebadge.exclamationmark",
                title: "Can't Read This Folder",
                message: "Markneat may need permission to open it. Check Privacy & Security in System Settings."
            ) {
                EmptyView()
            }
        } else if model.tree?.isLoaded("") == true, model.children(of: "").isEmpty {
            CompactEmptyState(
                systemImage: "doc.text",
                title: "No Markdown Files",
                message: "Markdown files and folders in this workspace show here."
            ) {
                Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
            }
        }
    }
}
