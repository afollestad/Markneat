import AppKit
import MarkneatKit
import SwiftUI

/// A file, or a folder followed by its children while it's open. A folder is a row of its own rather than a
/// `DisclosureGroup`, whose caret the outline draws ahead of the folder's pill, out of line with the pills of the files
/// beside it. So rows indent themselves by `depth`, the pill opens and closes the folder, and → and ← stand in for the
/// outline's (`SidebarRowName`).
struct SidebarNodeRow: View, Equatable {
    static let indentPerLevel: CGFloat = 13

    let node: FileTreeNode
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        switch node.kind {
        case .folder:
            let isExpanded = node.isExpandable && model.isExpanded(node.relativePath)
            SidebarFolderRow(node: node, indent: indent, isExpanded: isExpanded, model: model)
            if isExpanded {
                SidebarFolderContents(folder: node.relativePath, depth: depth + 1, model: model)
            }
        case .markdown, .other:
            SidebarFileRow(node: node, indent: indent, model: model)
        }
    }

    private var indent: CGFloat {
        CGFloat(depth) * Self.indentPerLevel
    }

    static func == (lhs: SidebarNodeRow, rhs: SidebarNodeRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.model === rhs.model
    }
}

private struct SidebarFolderRow: View, Equatable {
    let node: FileTreeNode
    let indent: CGFloat
    let isExpanded: Bool
    let model: WorkspaceWindowModel

    static func == (lhs: SidebarFolderRow, rhs: SidebarFolderRow) -> Bool {
        lhs.node == rhs.node && lhs.indent == rhs.indent && lhs.isExpanded == rhs.isExpanded && lhs.model === rhs.model
    }

    var body: some View {
        HStack(spacing: 8) {
            SidebarFolderToggle(isExpanded: isExpanded) {
                model.setExpanded(!model.isExpanded(node.relativePath), folder: node.relativePath)
            }
            .disabled(!node.isExpandable)
            SidebarRowName(node: node, model: model)
            Spacer(minLength: 4)
        }
        .padding(.leading, indent)
        .tag(node.relativePath)
        .help(node.isCycle ? "This folder leads back to a folder above it" : node.name)
        .contextMenu {
            SidebarItemMenu(node: node, folder: node.relativePath, model: model)
        }
    }
}

private struct SidebarFileRow: View, Equatable {
    let node: FileTreeNode
    let indent: CGFloat
    let model: WorkspaceWindowModel

    static func == (lhs: SidebarFileRow, rhs: SidebarFileRow) -> Bool {
        lhs.node == rhs.node && lhs.indent == rhs.indent && lhs.model === rhs.model
    }

    var body: some View {
        HStack(spacing: 8) {
            SidebarPill(tint: node.kind == .markdown ? .primary : .secondary) {
                Image(systemName: node.kind == .markdown ? "text.alignleft" : "doc")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(BadgeTint(color: Color.primary.opacity(node.kind == .markdown ? 0.7 : 0.4)))
            }
            .accessibilityHidden(true)
            SidebarRowName(node: node, model: model)
                // Shown only with Show All Files, and dimmed, since Markneat opens only Markdown.
                .opacity(node.kind == .other ? 0.5 : 1)
            Spacer(minLength: 4)
        }
        .padding(.leading, indent)
        .tag(node.relativePath)
        .contextMenu {
            SidebarItemMenu(node: node, folder: WorkspacePaths.parent(of: node.relativePath), model: model)
        }
    }
}

private struct SidebarItemMenu: View {
    let node: FileTreeNode
    /// Where New File and New Folder put things: the folder itself, or a file's folder.
    let folder: String
    let model: WorkspaceWindowModel

    var body: some View {
        SidebarCreateMenu(folder: folder, model: model)
        Divider()
        Button(MenuCommand.rename.title) { model.beginRename(node.relativePath) }
        Button(MenuCommand.revealInFinder.title) { model.revealInFinder(node.relativePath) }
        Divider()
        Button(MenuCommand.moveToTrash.title) { Task { await model.moveToTrash(node.relativePath) } }
    }
}

/// The pill under a file's glyph or a folder's toggle. Every one is the same width, so the names beside them line up.
struct SidebarPill<Content: View>: View {
    let tint: Color
    var fillOpacity = 0.16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: 26, height: 16)
            .background(
                RoundedRectangle(cornerRadius: AppMetrics.badgeCornerRadius, style: .continuous)
                    .fill(BadgeTint(color: tint).opacity(fillOpacity))
            )
    }
}
