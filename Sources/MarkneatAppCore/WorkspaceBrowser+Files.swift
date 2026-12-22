import Foundation
import MarkneatKit

/// Notes and folders made, renamed, and deleted from the watch, by the sidebar's rules (`AppServices+Items.swift`), but
/// with nothing to undo: Recently Deleted keeps what goes.
extension WorkspaceBrowser {
    /// Makes a note of `text` in `folder`, named after its first line. With `isLocked`, which takes the notes unlocked, it's
    /// locked from the start, and named `name`, or left untitled.
    package func newNote(_ text: String, in folder: String, named name: String? = nil, isLocked: Bool = false) async -> FileOutcome {
        let failure = "Couldn't Create a Note"
        let key = isLocked ? services.notes.key : nil
        guard !isLocked || key != nil else {
            return .failed(WorkspaceError(failure, NotesLockService.LockingError.needsPassword))
        }
        return await create(failure, in: folder, isLocked: isLocked) { files, parent in
            try files.createNote(in: parent, text: text, named: name, key: key)
        }
    }

    package func newFolder(named name: String, in folder: String) async -> FileOutcome {
        await create("Couldn't Create a Folder", in: folder) { files, parent in
            try files.createFolder(in: parent, named: name)
        }
    }

    /// Renames `path`, carrying what this device keeps of it over, and the links to it in other notes.
    package func rename(_ path: String, to name: String) async -> FileOutcome {
        let failure = "Couldn't Rename “\((path as NSString).lastPathComponent)”"
        guard let root else {
            return .failed(WorkspaceError(failure, message: Self.unreadable))
        }
        if let refusal = services.renameRefusal(ofReceived: path, in: workspace, root: root)
            ?? services.renameRefusal(ofFolder: path, root: root) {
            return .failed(refusal)
        }
        let url = WorkspacePaths.url(of: path, in: root)
        let realPath = FileTreeLister.realPath(of: url)
        let files = services.files
        renamingFrom.insert(path)
        defer { renamingFrom.remove(path) }
        let renamed: URL
        do {
            renamed = try await FileWork.offMain { try files.rename(url, to: name) }
        } catch {
            return .failed(WorkspaceError(failure, error))
        }
        let newPath = Self.join(WorkspacePaths.parent(of: path), renamed.lastPathComponent)
        guard newPath != path else {
            return .done(path)
        }
        services.summaries.itemMoved(from: realPath, to: FileTreeLister.realPath(of: renamed))
        services.workspaceState.itemMoved(from: path, to: newPath, in: workspace)
        services.iCloud.itemMoved(from: path, to: newPath, in: workspace)
        tagIndex?.itemMoved(from: path, to: newPath)
        refreshNotePaths()
        await load(WorkspacePaths.parent(of: path))
        let notes = await services.notesToFollowLinksIn(root, from: url, to: renamed)
        let follow = await services.followLinks(from: url, to: renamed, in: notes, root: root, carried: false)
        return .done(newPath, warning: .unrewritten([], linking: follow.unrewritten, to: (path as NSString).lastPathComponent))
    }

    /// What deleting `path` asks first, naming a note as the watch lists it, without its extension.
    package func trashQuestion(_ path: String) -> TrashQuestion {
        let fileName = (path as NSString).lastPathComponent
        let node = node(at: path)
        // By its path when unlisted: the tag filter lists notes in folders never listed.
        let isNote = node.map { $0.kind == .markdown } ?? MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: fileName))
        let name = isNote ? (fileName as NSString).deletingPathExtension : nil
        let isFolder = node.map { $0.kind == .folder && !$0.isSymbolicLink } ?? false
        return services.trashQuestion(path, named: name, isFolder: isFolder, in: workspace, words: .watch)
    }

    /// Moves `path` to Recently Deleted, once `trashQuestion(_:)` asked, leaving the notes in it other people share with
    /// this account, and stopping sharing the person's own.
    package func moveToTrash(_ path: String) async -> FileOutcome {
        let failure = TrashWords.watch.failure((path as NSString).lastPathComponent)
        guard let root else {
            return .failed(WorkspaceError(failure, message: Self.unreadable))
        }
        // The question asked whether to stop sharing what it holds.
        let answer = services.trashStopsSharing(path, in: workspace, words: .watch) == nil
            ? nil : services.iCloud.letTrashStopSharing(at: path, in: workspace)
        var trashed = false
        defer {
            if let answer, !trashed {
                services.iCloud.keepAskingToStopSharing(answer)
            }
        }
        await closeOpenFile(trashing: path)
        let url = WorkspacePaths.url(of: path, in: root)
        let left = services.leaveSharedNotes(at: path, in: workspace, root: root)
        if let first = left.first {
            left.forEach(forget)
            // Leaving takes the folders it empties too.
            var folder = WorkspacePaths.parent(of: first)
            while !folder.isEmpty, !FileManager.default.fileExists(atPath: WorkspacePaths.url(of: folder, in: root).path) {
                folder = WorkspacePaths.parent(of: folder)
            }
            await load(folder)
            guard FileManager.default.fileExists(atPath: url.path) else {
                return .done(path)
            }
        }
        var unsaved: [URL] = []
        if MarkdownFileTypes.isMarkdown(url) {
            // Its own images are those no other note shows, as saved.
            await services.sessions.flush(within: root)
            unsaved = services.sessions.sessionsWithUnsavedChanges.map(\.url)
        }
        let files = services.files
        let realPath = FileTreeLister.realPath(of: url)
        let item: TrashedItem?
        do {
            item = try await FileWork.onQueue { [unsaved] in try files.moveToTrash(url, root: root, unsaved: unsaved) }
        } catch {
            return .failed(WorkspaceError(failure, error))
        }
        services.summaries.itemTrashed(at: realPath)
        forget(path)
        await reloadFolders(of: item.map { Array($0.companions.keys) } ?? [], beside: path)
        trashed = item != nil
        if let answer, trashed {
            await services.iCloud.trashed(answering: answer)
        }
        return .done(path)
    }

    static let unreadable = "This workspace's folder can't be read."

    private func create(
        _ failure: String, in folder: String, isLocked: Bool = false, _ make: @escaping @Sendable (FileOperations, URL) throws -> URL
    ) async -> FileOutcome {
        guard let root else {
            return .failed(WorkspaceError(failure, message: Self.unreadable))
        }
        let files = services.files
        let parent = WorkspacePaths.url(of: folder, in: root)
        do {
            let url = try await FileWork.offMain { try make(files, parent) }
            if !url.hasDirectoryPath {
                services.summaries.fileCreated(at: url)
            }
            if isLocked {
                services.summaries.noteLocked(at: FileTreeLister.realPath(of: url))
                services.notes.noteActivity()
            }
            await load(folder)
            return .done(Self.join(folder, url.lastPathComponent))
        } catch {
            return .failed(WorkspaceError(failure, error))
        }
    }

    private func forget(_ path: String) {
        services.workspaceState.itemRemoved(path, in: workspace)
        tagIndex?.itemRemoved(path)
        refreshNotePaths()
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }
}

/// How a file command from the watch ended.
package enum FileOutcome: Equatable {
    /// It went ahead: the item's path now, and what it left undone.
    case done(String, warning: WorkspaceError? = nil)
    case failed(WorkspaceError)
}
