import AppKit
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A sidebar row's name, renamed in place: while the model renames the row, a field stands in for the label. Return or
/// clicking away saves, and Escape cancels. On the selected row, Return starts a rename, → and ← open and close
/// folders, and ⌫ or ⌘⌫ asks to move the item to the Trash.
struct SidebarRowName: View {
    let node: FileTreeNode
    let model: WorkspaceWindowModel
    @Environment(SidebarDragController.self) private var drag
    @Environment(\.sidebarRowPreview) private var preview

    var body: some View {
        if model.renaming == node.relativePath {
            // In the name's height, not the field's own, taller at smaller sizes: a summary's row would grow, moving those below.
            Text(node.name)
                .lineLimit(1)
                .hidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    SidebarRenameField(path: node.relativePath, original: node.name, model: model)
                        .id(model.renameSession)
                }
                .layoutPriority(1)
        } else {
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .background {
                    if model.selectedPath == node.relativePath {
                        SidebarRowKeyMonitor(onKey: handle)
                    }
                }
        }
    }

    /// Leaves every key alone while a drag is under way, which swallows them itself (`SidebarDragMonitor`).
    private func handle(_ key: SidebarRowKey) -> Bool {
        guard drag.isIdle else {
            return false
        }
        preview?.dismiss()
        let path = node.relativePath
        switch key {
        case .rename:
            model.beginRename(path)
            return true
        case .expand:
            guard node.isExpandable, !model.isExpanded(path) else {
                return false
            }
            model.setExpanded(true, folder: path)
            return true
        case .collapse:
            if node.kind == .folder, model.isExpanded(path) {
                model.setExpanded(false, folder: path)
                return true
            }
            let parent = WorkspacePaths.parent(of: path)
            // A list of notes, under the tag filters, doesn't list their folders.
            guard !parent.isEmpty, model.showsTree else {
                return false
            }
            model.select(parent)
            return true
        case .trash:
            model.confirmMoveToTrash(path)
            return true
        }
    }
}

/// Mounted fresh for each rename (`WorkspaceWindowModel.renameSession`), so the draft starts from the name even when
/// SwiftUI rebuilds the row mid-edit. Reports its end once, whichever comes first: Return, Escape, a click away, or the
/// field going.
private struct SidebarRenameField: View {
    /// How far the field's box reaches past its text, which stays where the label's was.
    private static let chromeInset: CGFloat = 4

    let path: String
    let original: String
    let model: WorkspaceWindowModel
    @State private var draft: String
    @State private var hasEnded = false

    init(path: String, original: String, model: WorkspaceWindowModel) {
        self.path = path
        self.original = original
        self.model = model
        _draft = State(initialValue: original)
    }

    var body: some View {
        InlineRenameField(
            text: $draft,
            font: NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize),
            accessibilityLabel: "Name",
            onCommit: commit,
            onCancel: cancel
        )
        .padding(.horizontal, Self.chromeInset)
        .modifier(InlineRenameChrome())
        .padding(.leading, -Self.chromeInset)
        // A field that goes mid-edit keeps what was typed, as clicking away does.
        .onDisappear(perform: commit)
    }

    private func commit() {
        end(with: InlineRenameField.committedName(draft, replacing: original))
    }

    private func cancel() {
        end(with: nil)
    }

    private func end(with name: String?) {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        Task { await model.endRename(path, to: name) }
    }
}
