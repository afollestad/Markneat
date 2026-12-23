import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A file, or a folder followed by its children while it's open. A folder is a row of its own rather than a
/// `DisclosureGroup`, whose caret the outline draws ahead of the folder's icon, out of line with the icons of the files
/// beside it. So rows indent themselves by `depth`, the icon opens and closes the folder, and → and ← stand in for the
/// outline's (`SidebarRowName`).
struct SidebarNodeRow: View, Equatable {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: SidebarFolderRow, rhs: SidebarFolderRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.isExpanded == rhs.isExpanded && lhs.model === rhs.model
    }

    var body: some View {
        HStack(spacing: SidebarRowMetrics.iconSpacing) {
            SidebarFolderToggle(isExpanded: isExpanded) {
                model.setExpanded(
                    !model.isExpanded(node.relativePath),
                    folder: node.relativePath,
                    animation: SidebarFolderToggle.animation(reducesMotion: reduceMotion)
                )
            }
            .disabled(!node.isExpandable)
            SidebarRowName(node: node, model: model)
            Spacer(minLength: SidebarRowMetrics.trailingGap)
        }
        .sidebarIndent(atDepth: depth)
        .sidebarDrag(node.relativePath, drag: drag, isEnabled: model.renaming == nil)
        .tag(node.relativePath)
        .help(node.isCycle ? "This folder leads back to a folder above it" : node.name)
        // The name is in the row already, so only a cycle is worth a hint.
        .accessibilityHint("", isEnabled: !node.isCycle)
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
    /// `SidebarFileRowContent.folder`.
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
        SidebarFileRowContent(node: node, summary: summary, tags: tags, mark: mark, folder: folder) {
            SidebarRowName(node: node, model: model)
        }
        .sidebarIndent(atDepth: depth)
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
        .popover(isPresented: editsTags, arrowEdge: .trailing) {
            SidebarNoteTags(path: node.relativePath, model: model, isCompact: true)
                .frame(width: 264)
        }
        .sidebarRowFill(node.relativePath, depth: depth)
        .onHover { hover($0) }
        // A row renamed or moved away while the pointer is on it gets no exit, and its popover no dismissal.
        .onDisappear {
            hover(false)
            if model.tagEditorPath == node.relativePath {
                model.tagEditorPath = nil
            }
        }
    }

    /// Whether Tags… shows this note's tags (`WorkspaceWindowModel.tagEditorPath`).
    private var editsTags: Binding<Bool> {
        Binding {
            model.tagEditorPath == node.relativePath
        } set: { shows in
            if !shows, model.tagEditorPath == node.relativePath {
                model.tagEditorPath = nil
            }
        }
    }

    private func hover(_ inside: Bool) {
        guard node.kind == .markdown, let preview else {
            return
        }
        let content = SidebarRowPreviewContent(name: node.name, summary: summary, tags: tags, rowSize: rowSize)
        preview.hover(node.relativePath, content: content, inside: inside)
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

/// The pinned notes under a Pinned header, then `rest` under a Notes header; `rest` alone while nothing's pinned, as
/// a section even without a header would give the table rows of its own.
struct SidebarPinnedSections<Rest: View>: View {
    /// Whether `rest` is the notes the tag filters list, rather than the tree.
    let filtered: Bool
    let model: WorkspaceWindowModel
    @ViewBuilder let rest: Rest

    var body: some View {
        let pinned = filtered ? model.filteredFiles(pinned: true) : model.pinnedFiles()
        let hasRest = !(filtered ? model.filteredFiles(pinned: false) : model.children(of: "")).isEmpty
        if pinned.isEmpty {
            rest
        } else {
            Section("Pinned") {
                ForEach(pinned) { node in
                    SidebarFileRow(
                        node: node,
                        depth: 0,
                        summary: model.summary(for: node),
                        tags: model.tags(for: node),
                        mark: model.sharedMark(for: node),
                        folder: WorkspacePaths.parent(of: node.relativePath),
                        model: model
                    )
                }
            }
            if hasRest {
                Section("Notes") {
                    rest
                }
            }
        }
    }
}
