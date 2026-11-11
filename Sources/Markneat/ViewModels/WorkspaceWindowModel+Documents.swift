import Foundation
import MarkneatEditor
import MarkneatKit

/// Opening, switching, and closing the window's file, and what can be done about its state on disk.
extension WorkspaceWindowModel {
    // MARK: - Selection

    /// The sidebar selected `path`: a Markdown file opens, anything else only selects.
    func select(_ path: String?) {
        selectedPath = path
        guard let path, node(at: path)?.kind == .markdown else {
            return
        }
        Task { await open(path) }
    }

    /// Selects `path` and opens it if it's a Markdown file, expanding the folders above it first. A file the sidebar
    /// doesn't list (in a hidden folder, say) still opens; one that's gone from disk is forgotten instead.
    @discardableResult
    func reveal(_ path: String) -> Task<Void, Never> {
        Task {
            for folder in WorkspacePaths.ancestors(of: path) {
                await load(WorkspacePaths.parent(of: folder))
                // A hidden folder isn't in the sidebar to open; its file opens anyway, below.
                if node(at: folder) != nil, !isExpanded(folder) {
                    setExpanded(true, folder: folder)
                }
                await load(folder)
            }
            await load(WorkspacePaths.parent(of: path))
            guard isActive, let root else {
                return
            }
            let url = WorkspacePaths.url(of: path, in: root)
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
                services.workspaceState.update(workspace) { state in
                    if state.selectedFile == path {
                        state.selectedFile = nil
                    }
                }
                return
            }
            selectedPath = path
            if !isFolder.boolValue, MarkdownFileTypes.isMarkdown(url) {
                await open(path)
            }
        }
    }

    // MARK: - Switching

    /// Whether the open file shows as its Markdown source: the window's mode, or a new file waiting for its first line.
    var isShowingSource: Bool {
        showsSource || document?.opensInSource == true
    }

    /// Switches between the rendered view and source mode. Typing in source mode is committed first, so the rendered
    /// view shows it.
    func toggleSource() async {
        guard isShowingSource else {
            showsSource = true
            return
        }
        await document?.commitPendingText()
        document?.opensInSource = false
        showsSource = false
        // The text view that may have had the keyboard is going; the rendered view takes it if nothing else has it, so
        // the scroll keys still work.
        document?.renderedEditor.focus()
    }

    /// Opens `path` in the editor, closing the file open now first. `focusingEditor` puts the caret in it, as for a new
    /// file; until the rendered view takes typing, that also shows this one file in source mode.
    func open(_ path: String, focusingEditor: Bool = false) async {
        await switchDocument(to: path, focusingEditor: focusingEditor)
    }

    /// Closes the open file. Its edits couldn't be saved when it's still open after; the window then asks whether to
    /// discard them. A switch asked for meanwhile may have opened another file, so callers check what's open now.
    func closeOpenFile() async {
        await switchDocument(to: nil, focusingEditor: false)
        // A newer switch skips this one; wait for it, and any after it, so what's open now is settled.
        while let latest = switching {
            await latest.value
            if switching == latest {
                break
            }
        }
    }

    /// One switch at a time: each waits for the one before, and only the latest asked for goes ahead, so picking files
    /// faster than they save never leaves the editor on one file and the sidebar on another.
    private func switchDocument(to path: String?, focusingEditor: Bool) async {
        switchGeneration += 1
        let generation = switchGeneration
        let previous = switching
        let task = Task {
            await previous?.value
            guard generation == switchGeneration, isActive else {
                return
            }
            await performSwitch(to: path, focusingEditor: focusingEditor)
        }
        switching = task
        await task.value
    }

    private func performSwitch(to path: String?, focusingEditor: Bool) async {
        if let path, path == openFile {
            if focusingEditor {
                document?.editor.focus()
            }
            return
        }
        guard await closeDocument(switchingTo: path), isActive, let path, let root else {
            return
        }
        openFile = path
        services.workspaceState.update(workspace) { $0.selectedFile = path }
        let url = WorkspacePaths.url(of: path, in: root)
        openFileRealPath = FileTreeLister.realPath(of: url)
        let content: OpenDocument.Content = switch services.sessions.claim(url, by: owner) {
        case .session(let session):
            .session(session)
        case .openElsewhere(let other):
            .elsewhere(other)
        }
        let document = OpenDocument(
            content: content,
            clock: services.clock,
            onTextChange: { [weak self] in self?.documentTextChanged() },
            onMove: { [weak self] url in self?.openFileMoved(to: url) }
        )
        let settings = services.settings
        document.editor.onSpellingChange = { value in settings.update { $0.checksSpelling = value } }
        document.editor.onGrammarChange = { value in settings.update { $0.checksGrammar = value } }
        document.opensInSource = focusingEditor
        self.document = document
        document.needsText = isShowingSource
        document.start()
        if focusingEditor {
            document.editor.focus()
        }
    }

    /// Saves and lets go of the open file. Typing that lands while it saves is saved too; edits that won't save keep it
    /// open and ask whether to discard them before going to `next`.
    private func closeDocument(switchingTo next: String?) async -> Bool {
        guard let document, let openFile else {
            return true
        }
        autoNameTimer?.cancel()
        if let session = document.session {
            var released = false
            // Commits without stopping: a release that fails keeps the file open, still following its session.
            for _ in 0..<3 where !released {
                await document.commitPendingText()
                released = await services.sessions.release(session, by: owner)
                if !released, !session.hasUncommittedEdits {
                    break
                }
            }
            guard released else {
                // The sidebar goes back to the file still open, so its keys act on that, not the one asked for.
                selectedPath = openFile
                confirmation = .discardUnsavedEdits(file: openFile, then: next)
                return false
            }
            services.windows.sessionReleased(at: session.url)
        }
        forget(document)
        return true
    }

    /// Lets go of the open file's unsaved edits and goes where the person was headed.
    func discardUnsavedEdits(then next: String?) async {
        guard let document else {
            return
        }
        let file = openFile
        if let session = document.session {
            await services.sessions.release(session, by: owner, discardingChanges: true)
            services.windows.sessionReleased(at: session.url)
        }
        forget(document)
        services.workspaceState.update(workspace) { state in
            if state.selectedFile == file {
                state.selectedFile = nil
            }
        }
        if let next {
            // The refused switch put the sidebar back on the file just let go; it follows to the one opening now.
            selectedPath = next
            await open(next)
        }
    }

    private func forget(_ document: OpenDocument) {
        document.stop()
        guard self.document === document else {
            return
        }
        self.document = nil
        openFile = nil
        openFileRealPath = nil
    }

    // MARK: - Another window has it

    /// Brings forward the window holding the file this one can't open, or opens it here once nothing holds it.
    func showOwningWindow() {
        guard case .elsewhere(let other) = document?.content else {
            return
        }
        if let model = services.windows.model(owning: other) {
            services.windows.focus(model)
        } else {
            Task { await reclaimOpenFile() }
        }
    }

    /// Another window let go of the file at `url`: if this one was showing that it's open elsewhere, it opens it now,
    /// unless the person has asked for another file meanwhile.
    func fileReleased(at url: URL) {
        guard case .elsewhere = document?.content, let open = openFileURL, open.canonicalFilePath == url.canonicalFilePath else {
            return
        }
        let generation = switchGeneration
        Task { await reclaimOpenFile(ifStill: generation) }
    }

    private func reclaimOpenFile(ifStill generation: Int? = nil) async {
        guard generation.map({ $0 == switchGeneration }) ?? true, case .elsewhere = document?.content, let path = openFile,
              let document else {
            return
        }
        forget(document)
        await open(path)
    }

    // MARK: - Moves

    /// The session followed its file to `url`. A move within the workspace keeps it open under its new path; one out of
    /// the workspace closes it here. A new name someone gave it outside Markneat ends auto-naming, as renaming it in
    /// the sidebar does.
    func openFileMoved(to url: URL) {
        guard let root, let old = openFile else {
            return
        }
        guard let path = WorkspacePaths.relativePath(of: url, in: root), !path.isEmpty else {
            services.workspaceState.itemRemoved(old, in: workspace)
            Task { await closeOpenFile() }
            return
        }
        openFile = path
        if selectedPath == old {
            selectedPath = path
        }
        openFileRealPath = FileTreeLister.realPath(of: url)
        services.workspaceState.itemMoved(from: old, to: path, in: workspace)
        let isOwnRename = ([old] + WorkspacePaths.ancestors(of: old)).contains(where: renamingFrom.contains)
        if !isOwnRename, (old as NSString).lastPathComponent != url.lastPathComponent {
            services.workspaceState.setAutoNamed(false, path, in: workspace)
        }
    }

    // MARK: - Acting on the file

    /// What the editor shows text with.
    var editorSettings: AppSettings {
        services.settings.settings
    }

    /// Saves now (⌘S, Retry), with whatever was just typed.
    func saveOpenFile() async {
        guard let document, let session = document.session else {
            return
        }
        await document.commitPendingText()
        await session.save()
    }

    /// Keeps this version over the one that changed on disk.
    func keepMyVersion() async {
        guard let document, let session = document.session else {
            return
        }
        await document.commitPendingText()
        await session.keepMine()
    }

    /// Takes the version on disk, discarding unsaved edits. Typing not committed yet goes when the reload reaches the
    /// editor, and stays tracked if a newer change on disk turns this into another conflict first.
    func useVersionOnDisk() async {
        guard let document, let session = document.session else {
            return
        }
        document.cancelPendingCommit()
        await session.useTheirs()
    }

    /// Writes a deleted file back where it was.
    func restoreDeletedFile() async {
        guard let document, let session = document.session else {
            return
        }
        await document.commitPendingText()
        await session.recreate()
    }

    /// Closes a deleted file, letting its edits go.
    func closeDeletedFile() async {
        await discardUnsavedEdits(then: nil)
    }

    /// Why the open file's edits couldn't be saved, for the question about discarding them.
    var unsavedReason: String {
        guard let session = document?.session else {
            return "Discard your changes to go on?"
        }
        if session.hasConflict {
            return "It changed on disk while you were editing it. Keep your version first, or discard your changes."
        }
        if session.isDeleted {
            return "It was deleted. Restore it first, or discard your changes."
        }
        if session.readOnlyReason != nil {
            return "It's read-only now. Discard your changes to go on?"
        }
        return (session.saveFailure.map { $0 + " " } ?? "") + "Discard your changes to go on?"
    }
}
