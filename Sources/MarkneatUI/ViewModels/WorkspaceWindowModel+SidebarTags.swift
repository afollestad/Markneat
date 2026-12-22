import Foundation
import MarkneatAppCore
import MarkneatKit

/// A note's tags changed from its menu in the sidebar (Tags…) on disk, a step on the sidebar's file undo each.
extension WorkspaceWindowModel {
    package func canEditTags(of node: FileTreeNode) -> Bool {
        guard node.kind == .markdown, services.tagRefusal(of: node.relativePath, in: workspace) == nil else {
            return false
        }
        // The popover reads tags from the index, which keeps none of a locked note's: only its editor shows them.
        if isLocked(node.relativePath), node.relativePath != openFile || hidesEditor || document?.session?.isShut != false {
            return false
        }
        return node.relativePath != openFile || document?.session?.isEditable != false
    }

    /// Tags…: the open note's editor opens its header's new tag, as Insert ▸ Tags does; otherwise the note's tags show
    /// in the sidebar (`tagEditorPath`).
    package func editTags(of path: String) {
        if path == openFile, !hidesEditor, let document {
            let inserted = showsSource ? document.editor.insert(.tags) : document.renderedEditor.insert(.tags)
            if inserted {
                return
            }
        }
        tagEditorPath = path
    }

    package func suggestedTags(for path: String, typed: String) -> [String] {
        TagSuggestions.matching(typed, in: tagsByUse(), excluding: tagIndex?.tags(for: path).tags ?? [])
    }

    package func addTag(_ tag: String, to path: String) async {
        let tag = tag.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty else {
            return
        }
        await changeTags(.addTag(tag), of: path, named: "Add Tag")
    }

    package func removeTag(_ tag: String, from path: String) async {
        await changeTags(.removeTag(tag), of: path, named: "Remove Tag")
    }

    private func changeTags(_ edit: FrontMatterEdit, of path: String, named name: String) async {
        tagEditorError = nil
        if let lock = services.tagRefusal(of: path, in: workspace) {
            report(WorkspaceError("Couldn't \(name)", message: lock.message()), about: path)
            return
        }
        await undoably(name) { [self] in
            do {
                guard let written = try await writeTags(edit, of: path) else {
                    return nil
                }
                return tagsUndoStep(name, edit, undoing: written, at: path)
            } catch {
                report(WorkspaceError("Couldn't \(name)", error), about: path)
                return nil
            }
        }
    }

    private func report(_ error: WorkspaceError, about path: String) {
        if tagEditorPath == path {
            tagEditorError = error.message
        } else {
            self.error = error
        }
    }

    /// nil when it changed nothing.
    private func writeTags(_ edit: FrontMatterEdit, of path: String) async throws -> NoteTagWriter.Written? {
        await saveOpenNotes()
        let written = try await services.editTags(edit, at: place(of: path))
        tagIndex?.recheck([path])
        return written
    }

    /// The step that undoes `edit` as `written`; one that found nothing to change has nothing to undo.
    private func tagsUndoStep(
        _ name: String, _ edit: FrontMatterEdit, undoing written: NoteTagWriter.Written?, at path: String
    ) -> FileUndoStep {
        FileUndoStep(name, notes: tagged(path)) { model in
            if let written {
                await model.saveOpenNotes()
                try await model.services.undoTags(written)
                model.tagIndex?.recheck([path])
            }
            return model.tagsRedoStep(name, edit, at: path)
        }
    }

    private func tagged(_ path: String) -> [URL] {
        (try? place(of: path)).map { [$0] } ?? []
    }

    private func tagsRedoStep(_ name: String, _ edit: FrontMatterEdit, at path: String) -> FileUndoStep {
        FileUndoStep(name, notes: tagged(path)) { model in
            let written = try await model.writeTags(edit, of: path)
            return model.tagsUndoStep(name, edit, undoing: written, at: path)
        }
    }
}
