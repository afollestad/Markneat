import AppKit
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A file, or a folder followed by its children while it's open. A folder is a row of its own rather than a
/// `DisclosureGroup`, whose caret the outline draws ahead of the folder's pill, out of line with the pills of the files
/// beside it. So rows indent themselves by `depth`, the pill opens and closes the folder, and → and ← stand in for the
/// outline's (`SidebarRowName`).
struct SidebarNodeRow: View, Equatable {
    static let indentPerLevel: CGFloat = 20
    /// Between a row's pill and its name.
    static let pillSpacing: CGFloat = 8
    static let trailingGap: CGFloat = 4

    let node: FileTreeNode
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        switch node.kind {
        case .folder:
            let isExpanded = node.isExpandable && model.isExpanded(node.relativePath)
            SidebarFolderRow(node: node, depth: depth, isExpanded: isExpanded, model: model)
            if isExpanded {
                SidebarFolderContents(folder: node.relativePath, depth: depth + 1, model: model)
            }
        case .markdown, .other:
            SidebarFileRow(
                node: node,
                depth: depth,
                summary: model.summary(for: node),
                tags: model.tags(for: node),
                mark: model.sharedMark(for: node),
                model: model
            )
        }
    }

    static func indent(atDepth depth: Int) -> CGFloat {
        CGFloat(depth) * indentPerLevel
    }

    static func == (lhs: SidebarNodeRow, rhs: SidebarNodeRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.model === rhs.model
    }
}

private struct SidebarFolderRow: View, Equatable {
    let node: FileTreeNode
    let depth: Int
    let isExpanded: Bool
    let model: WorkspaceWindowModel
    @Environment(SidebarDragController.self) private var drag

    static func == (lhs: SidebarFolderRow, rhs: SidebarFolderRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.isExpanded == rhs.isExpanded && lhs.model === rhs.model
    }

    var body: some View {
        HStack(spacing: SidebarNodeRow.pillSpacing) {
            SidebarFolderToggle(isExpanded: isExpanded) {
                model.setExpanded(!model.isExpanded(node.relativePath), folder: node.relativePath)
            }
            .disabled(!node.isExpandable)
            SidebarRowName(node: node, model: model)
            Spacer(minLength: SidebarNodeRow.trailingGap)
        }
        .padding(.leading, SidebarNodeRow.indent(atDepth: depth))
        .sidebarDrag(node.relativePath, drag: drag, isEnabled: model.renaming == nil)
        .tag(node.relativePath)
        .help(node.isCycle ? "This folder leads back to a folder above it" : node.name)
        .contextMenu {
            SidebarItemMenu(node: node, folder: node.relativePath, model: model)
        }
        .sidebarRowFill(node.relativePath, depth: depth)
    }
}

struct SidebarFileRow: View, Equatable {
    let node: FileTreeNode
    let depth: Int
    let summary: FileSummary?
    let tags: FileTags?
    let mark: SharedMark?
    /// Shown dimmed after the name, in a list of notes from all over the workspace; `nil` in the tree.
    var folder: String?
    let model: WorkspaceWindowModel
    @Environment(SidebarDragController.self) private var drag
    @Environment(\.sidebarRowPreview) private var preview
    @Environment(\.sidebarRowSize) private var rowSize

    static func == (lhs: SidebarFileRow, rhs: SidebarFileRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.summary === rhs.summary && lhs.tags === rhs.tags
            && lhs.mark == rhs.mark && lhs.folder == rhs.folder && lhs.model === rhs.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            // The pill centers on the name alone, in line with the folder toggles, never across both lines.
            HStack(spacing: SidebarNodeRow.pillSpacing) {
                if let mark {
                    SidebarSharedPill(mark: mark)
                } else {
                    SidebarPill(tint: node.kind == .markdown ? .primary : .secondary) {
                        Image(systemName: node.kind == .markdown ? "text.alignleft" : "doc")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(BadgeTint(color: Color.primary.opacity(node.kind == .markdown ? 0.7 : 0.4)))
                    }
                    .accessibilityHidden(true)
                }
                SidebarRowName(node: node, model: model)
                    // Shown only with Show All Files, and dimmed, since Markneat opens only Markdown.
                    .opacity(node.kind == .other ? 0.5 : 1)
                if let folder, !folder.isEmpty {
                    Text(folder)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .accessibilityLabel("in \(folder)")
                }
                Spacer(minLength: SidebarNodeRow.trailingGap)
            }
            if let summary {
                SidebarRowSummary(summary: summary)
                    .padding(.leading, SidebarPillMetrics.width + SidebarNodeRow.pillSpacing)
                SidebarRowTasks(summary: summary)
                    .padding(.leading, SidebarPillMetrics.width + SidebarNodeRow.pillSpacing)
            }
            if let tags {
                SidebarRowTags(tags: tags)
                    .padding(.top, SidebarRowTags.gapAbove)
                    .padding(.leading, SidebarPillMetrics.width + SidebarNodeRow.pillSpacing)
            }
        }
        .padding(.leading, SidebarNodeRow.indent(atDepth: depth))
        .sidebarDrag(node.relativePath, drag: drag, isEnabled: model.renaming == nil)
        .tag(node.relativePath)
        .contextMenu {
            // A list of notes from all over the workspace has no folder to make new ones in.
            SidebarItemMenu(node: node, folder: folder == nil ? WorkspacePaths.parent(of: node.relativePath) : nil, model: model)
        }
        .task(id: node) {
            if let summary {
                await model.watch(summary)
            }
        }
        .sidebarRowFill(node.relativePath, depth: depth)
        .onHover { hover($0) }
        // A row renamed or moved away while the pointer is on it gets no exit.
        .onDisappear { hover(false) }
    }

    private func hover(_ inside: Bool) {
        guard node.kind == .markdown, let preview else {
            return
        }
        let content = SidebarRowPreviewContent(name: node.name, summary: summary, tags: tags, rowSize: rowSize)
        preview.hover(node.relativePath, content: content, inside: inside)
    }
}

private struct SidebarItemMenu: View {
    let node: FileTreeNode
    /// Where New File and New Folder put things: the folder itself, or a file's folder; `nil` offers neither.
    let folder: String?
    let model: WorkspaceWindowModel

    var body: some View {
        if let folder {
            SidebarCreateMenu(folder: folder, model: model)
            Divider()
        }
        Button(MenuCommand.rename.title) { model.beginRename(node.relativePath) }
        Button(MenuCommand.revealInFinder.title) { model.revealInFinder(node.relativePath) }
        Divider()
        SidebarTransferMenu(path: node.relativePath, copying: false, model: model)
        SidebarTransferMenu(path: node.relativePath, copying: true, model: model)
        Divider()
        Button(model.trashTitle(for: node.relativePath)) { model.confirmMoveToTrash(node.relativePath) }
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
            Task { await model.transfer(path, to: destination.place, copying: copying) }
        }
    }
}

extension View {
    /// A row's click and drag, in the order the drag needs (`sidebarDragSource`). Its frame is measured outside the
    /// row's padding (`sidebarRowFill`).
    func sidebarDrag(_ path: String, drag: SidebarDragController, isEnabled: Bool) -> some View {
        sidebarRowClick(isEnabled: drag.isIdle) { drag.click(path) }
            .sidebarDragFade(path, drag: drag)
            .sidebarDragSource(path, drag: drag, isEnabled: isEnabled)
    }
}

/// The pill under a file's glyph or a folder's toggle. Every one is the same width, so the names beside them line up.
struct SidebarPill<Content: View>: View {
    let tint: Color
    var fillOpacity = 0.16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: SidebarPillMetrics.width, height: 16)
            .background(
                RoundedRectangle(cornerRadius: AppMetrics.badgeCornerRadius, style: .continuous)
                    .fill(BadgeTint(color: tint).opacity(fillOpacity))
            )
    }
}

private struct SidebarSharedPill: View {
    let mark: SharedMark
    @Environment(\.appAccent) private var accent

    var body: some View {
        let tint = isDetached ? Color.secondary : Color(nsColor: accent)
        SidebarPill(tint: tint) {
            Image(systemName: isDetached ? "person.2.slash.fill" : "person.2.fill")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(BadgeTint(color: tint))
        }
        .help(mark.label)
        .accessibilityElement()
        .accessibilityLabel(mark.label)
    }

    private var isDetached: Bool {
        if case .received(let note) = mark {
            return note.isDetached
        }
        return false
    }
}

enum SidebarPillMetrics {
    static let width: CGFloat = 20
}
