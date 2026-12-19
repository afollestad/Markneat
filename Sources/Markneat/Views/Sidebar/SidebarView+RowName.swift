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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.renaming == node.relativePath {
            // In the name's height, not the field's own, taller at smaller sizes: a summary's row would grow, moving those below.
            Text(node.name)
                .lineLimit(1)
                .hidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    SidebarRenameField(path: node.relativePath, rename: RenameDraft(node: node), model: model)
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
        let animation = SidebarFolderToggle.animation(reducesMotion: reduceMotion)
        switch key {
        case .rename:
            model.beginRename(path)
            return true
        case .expand:
            guard node.isExpandable, !model.isExpanded(path) else {
                return false
            }
            model.setExpanded(true, folder: path, animation: animation)
            return true
        case .collapse:
            if node.kind == .folder, model.isExpanded(path) {
                model.setExpanded(false, folder: path, animation: animation)
                return true
            }
            let parent = WorkspacePaths.parent(of: path)
            // A list of notes, under the tag filters or pinned, doesn't show their folders.
            guard !parent.isEmpty, model.showsTree, !model.isPinned(path) else {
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
    let model: WorkspaceWindowModel
    private let session: Int
    private let rename: RenameDraft
    @State private var draft: String
    @State private var hasEnded = false

    init(path: String, rename: RenameDraft, model: WorkspaceWindowModel) {
        self.path = path
        self.model = model
        self.rename = rename
        session = model.renameSession
        _draft = State(initialValue: rename.stem)
    }

    var body: some View {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize)
        HStack(spacing: 0) {
            InlineRenameField(
                text: $draft,
                font: font,
                accessibilityLabel: "Name",
                isStem: !rename.suffix.isEmpty,
                onCommit: commit,
                onCancel: cancel
            )
            // Over the field's trailing inset, so the extension reads as the name's.
            .padding(.trailing, rename.suffix.isEmpty ? 0 : -2)
            Text(verbatim: rename.suffix)
                .font(Font(font))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.chromeInset)
        .modifier(InlineRenameChrome())
        .padding(.leading, -Self.chromeInset)
        // A field that goes mid-edit keeps what was typed, as clicking away does.
        .onDisappear(perform: commit)
    }

    private func commit() {
        end(with: rename.name(draft))
    }

    private func cancel() {
        end(with: nil)
    }

    private func end(with name: String?) {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        Task { await model.endRename(path, to: name, session: session) }
    }
}
