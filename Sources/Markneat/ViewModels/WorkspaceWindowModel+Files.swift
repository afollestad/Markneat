import Foundation
import MarkneatKit

/// The sidebar's and File menu's commands on files and folders.
extension WorkspaceWindowModel {
    /// How long typing in a file ⌘N made must pause before the file takes its name from its first line.
    static let autoNameDelay = Duration.seconds(1)

    /// Where ⌘N and New Folder put things: the folder selected in the sidebar, else the open file's folder, else the
    /// workspace's root.
    var targetFolder: String {
        if let selectedPath, node(at: selectedPath)?.kind == .folder {
            return selectedPath
        }
        if let openFile {
            return WorkspacePaths.parent(of: openFile)
        }
        return ""
    }

    /// Creates `Untitled.md` in `folder`, or `targetFolder`, opens it with the caret in the editor, and names it after its first line
    /// as it's written (`AutoNamer`), until it's renamed by hand.
    func newFile(in folder: String? = nil) async {
        guard let root else {
            return
        }
        let folder = folder ?? targetFolder
        let files = services.files
        let parent = WorkspacePaths.url(of: folder, in: root)
        do {
            let url = try await Self.offMain { try files.createFile(in: parent) }
            let path = Self.join(folder, url.lastPathComponent)
            services.workspaceState.setAutoNamed(true, path, in: workspace)
            await reveal(folder: folder)
            selectedPath = path
            await open(path, focusingEditor: true)
        } catch {
            self.error = WorkspaceError("Couldn't Create a File", error)
        }
    }

    /// Creates `untitled folder` in `folder`, or `targetFolder`, and starts renaming it.
    func newFolder(in folder: String? = nil) async {
        guard let root else {
            return
        }
        let folder = folder ?? targetFolder
        let files = services.files
        let parent = WorkspacePaths.url(of: folder, in: root)
        do {
            let url = try await Self.offMain { try files.createFolder(in: parent) }
            let path = Self.join(folder, url.lastPathComponent)
            await reveal(folder: folder)
            selectedPath = path
            beginRename(path)
        } catch {
            self.error = WorkspaceError("Couldn't Create a Folder", error)
        }
    }

    /// Starts renaming `path` in place. Auto-naming waits: it would rename the file out from under the field.
    func beginRename(_ path: String) {
        autoNameTimer?.cancel()
        renameSession += 1
        renaming = path
    }

    /// Ends an in-place rename; `name` is `nil` when it was cancelled or left unchanged. A file renamed by hand stops
    /// taking its name from its first line.
    func endRename(_ path: String, to name: String?) async {
        guard renaming == path else {
            return
        }
        renaming = nil
        guard let name else {
            return
        }
        await undoably("Rename") { [self] in
            do {
                let state = services.workspaceState
                let wasAutoNamed = state.isAutoNamed(path, in: workspace)
                let old = try place(of: path)
                let newPath = try await rename(path, to: name)
                state.setAutoNamed(false, newPath, in: workspace)
                guard newPath != path else {
                    return nil
                }
                let follow = await followLinks(from: old, to: try place(of: newPath), carried: false)
                reportUnrewritten([], linking: follow.unrewritten, to: (path as NSString).lastPathComponent)
                return renameStep(newPath, back: (path as NSString).lastPathComponent, autoNamed: wasAutoNamed, followed: follow.followed)
            } catch {
                self.error = WorkspaceError("Couldn't Rename “\((path as NSString).lastPathComponent)”", error)
                return nil
            }
        }
    }

    /// Moves `path` to the Trash, letting go of the open file first when it's inside.
    func moveToTrash(_ path: String) async {
        await undoably("Move to Trash") { [self] in
            do {
                // Edits that won't save keep the open file: discarding them, should the person choose to, goes on to
                // trash it (`trashItem`).
                return try await trashItem(path)
            } catch {
                self.error = WorkspaceError("Couldn't Move “\((path as NSString).lastPathComponent)” to the Trash", error)
                return nil
            }
        }
    }

    func revealInFinder(_ path: String) {
        guard let root else {
            return
        }
        services.system.reveal([WorkspacePaths.url(of: path, in: root)])
    }

    /// Renames `path` in place and carries everything that refers to it over; returns its new path.
    @discardableResult
    func rename(_ path: String, to name: String) async throws -> String {
        guard let root else {
            return path
        }
        let files = services.files
        let url = WorkspacePaths.url(of: path, in: root)
        renamingFrom.insert(path)
        defer { renamingFrom.remove(path) }
        let renamed = try await Self.offMain { try files.rename(url, to: name) }
        let newPath = Self.join(WorkspacePaths.parent(of: path), renamed.lastPathComponent)
        guard newPath != path else {
            return path
        }
        services.workspaceState.itemMoved(from: path, to: newPath, in: workspace)
        expandedFolders = Set(expandedFolders.map { Self.moved($0, from: path, to: newPath) })
        selectedPath = selectedPath.map { Self.moved($0, from: path, to: newPath) }
        renaming = renaming.map { Self.moved($0, from: path, to: newPath) }
        if let openFile {
            self.openFile = Self.moved(openFile, from: path, to: newPath)
        }
        await load(WorkspacePaths.parent(of: path))
        // A renamed folder's open subfolders are listed under their new paths.
        await loadTree()
        return newPath
    }

    // MARK: - Auto-naming

    /// Typing in an auto-named file renames it after its first line once typing pauses.
    func documentTextChanged() {
        guard let openFile, services.workspaceState.isAutoNamed(openFile, in: workspace) else {
            return
        }
        autoNameTimer?.cancel()
        autoNameTimer = Task { [weak self, clock = services.clock] in
            do {
                try await clock.sleep(for: Self.autoNameDelay)
            } catch {
                return
            }
            await self?.autoName()
        }
    }

    /// Renames the open file after its first line, if it's still auto-named, isn't being renamed by hand, and the line
    /// suggests another name.
    func autoName() async {
        // An input method's composition keeps its text until the person picks a candidate; committing it now would
        // write the unconverted text. Naming waits for the next pause.
        guard document?.renderedEditor.isComposing != true, document?.editor.isComposing != true else {
            return
        }
        // The model, which both modes commit to; source mode's last keystrokes may still be on their way.
        await document?.commitPendingText()
        guard renaming == nil, let openFile, let url = openFileURL, services.workspaceState.isAutoNamed(openFile, in: workspace),
              let model = document?.session?.document else {
            return
        }
        guard let proposed = AutoNamer.proposedURL(for: url, document: model) else {
            return
        }
        let new: URL
        do {
            let renamed = try await rename(openFile, to: proposed.lastPathComponent)
            guard renamed != openFile else {
                return
            }
            new = try place(of: renamed)
        } catch {
            // Naming is a convenience: a clash or a locked folder leaves the name as it was until the next pause.
            return
        }
        // Links to it follow, as for a rename by hand (with nothing to undo), after any file operation under way, so
        // the next pause's follow comes after this one's. The person may be composing by then: a composition is left as
        // it is (a note holding one takes the rewrite as a conflict), and isn't interrupted by an alert.
        await serially { [self] in
            let follow = await followLinks(from: url, to: new, carried: false, finishingCompositions: false)
            if document?.renderedEditor.isComposing != true, document?.editor.isComposing != true {
                reportUnrewritten([], linking: follow.unrewritten, to: url.lastPathComponent)
            }
        }
    }

    // MARK: - Helpers

    /// Expands `folder` and the folders above it, listing each.
    func reveal(folder: String) async {
        let folders = folder.isEmpty ? [] : WorkspacePaths.ancestors(of: folder) + [folder]
        for path in folders where !isExpanded(path) {
            setExpanded(true, folder: path)
        }
        for path in [""] + folders {
            await load(path)
        }
    }

    /// `url`'s path in the workspace, from the folder it's in by its own name, or `nil` outside it. The relative path
    /// of the item itself would follow a symbolic link to wherever it leads, naming a moved `Link.md` by its target.
    func itemPath(of url: URL) -> String? {
        guard let root, let folder = WorkspacePaths.relativePath(of: url.deletingLastPathComponent(), in: root) else {
            return nil
        }
        return Self.join(folder, url.lastPathComponent)
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    static func moved(_ path: String, from old: String, to new: String) -> String {
        if path == old {
            return new
        }
        return path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
    }

    /// Runs file work off the main actor: coordination can wait on other processes, and copies take their time.
    @concurrent
    static func offMain<Result: Sendable>(_ work: @Sendable () throws -> Result) async throws -> Result {
        try work()
    }
}
