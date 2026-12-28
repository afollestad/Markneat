import MarkneatEditorCore
import MarkneatKit

/// Opening, switching, and closing the window's file, and what can be done about its state on disk.
extension WorkspaceWindowModel {
    // MARK: - Selection

    /// The selection when it's a Markdown file, the only kind that opens: the open note even before its folder lists it
    /// afresh (just renamed), which the iPhone's list would otherwise take for no selection and go back to.
    package var selectedNote: String? {
        guard let selectedPath, selectedPath == openFile || (node(at: selectedPath) ?? filteredFile(at: selectedPath))?.kind == .markdown else {
            return nil
        }
        return selectedPath
    }

    /// The sidebar selected `path`: a Markdown file opens, anything else only selects.
    package func select(_ path: String?) {
        selectedPath = path
        guard let path, (node(at: path) ?? filteredFile(at: path))?.kind == .markdown else {
            return
        }
        Task { await open(path) }
    }

    /// Selects `path` and opens it if it's a Markdown file, expanding the folders above it first, unless it's pinned and
    /// shows in the Pinned section. A file the sidebar doesn't list (in a hidden folder, say) still opens; one that's
    /// gone from disk is forgotten instead.
    @discardableResult
    func reveal(_ path: String) -> Task<Void, Never> {
        Task {
            let opensFolders = !isPinned(path)
            for folder in WorkspacePaths.ancestors(of: path) {
                await load(WorkspacePaths.parent(of: folder))
                // A hidden folder isn't in the sidebar to open; its file opens anyway, below.
                if opensFolders, node(at: folder) != nil, !isExpanded(folder) {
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

    /// Switches between the rendered view and source mode, the caret going to the same place in the other. Typing in
    /// source mode is committed first, and a composition in the rendered view, so each shows the other's last edit, and
    /// the rendered view's unsaved edits are written out off the main actor, not saved (`OpenDocument.prepareText()`);
    /// the rendered view's undo history goes, since its snapshots don't know the other mode's edits.
    package func toggleSource() async {
        let target = !(requestedShowsSource ?? showsSource)
        requestedShowsSource = target
        defer {
            if requestedShowsSource == target {
                requestedShowsSource = nil
            }
        }
        guard let document else {
            showsSource = target
            return
        }
        guard target != showsSource else {
            return
        }
        if !target {
            await document.commitPendingText()
            // A key composed while that parsed lands now, not as the source view goes: its commit would come after the
            // rendered view's first edits, and replace them with the text source mode had.
            while document.editor.isComposing, requestedShowsSource == target, showsSource, self.document === document {
                await document.commitPendingText()
            }
            // A later ⌘/ took it back while the commit landed.
            guard requestedShowsSource == target, showsSource, self.document === document else {
                return
            }
            // Read once: letting go of the keyboard below switches input contexts, which turns the run loop, where a save
            // can re-base the session's document; the caret counts in this one.
            let shown = document.session?.document
            let caret = document.renderedCaret(forSourceLocation: document.editor.selectedLocation(), in: shown)
            document.editor.releaseKeyboard()
            showsSource = false
            document.renderedEditor.resetUndo()
            // The text view that may have had the keyboard is going; the rendered view takes it, with the caret where
            // source mode's was, if nothing else has it.
            document.renderedEditor.focus(at: caret, in: shown)
        } else {
            document.renderedEditor.finishComposition()
            // Unsaved edits are written out off the main actor first, where a large document's would stall the switch;
            // typing or a composition that lands meanwhile has them written out again.
            while document.textNeedsPreparing, requestedShowsSource == target, !showsSource, self.document === document {
                await document.prepareText()
                document.renderedEditor.finishComposition()
            }
            // A later ⌘/ took it back meanwhile.
            guard requestedShowsSource == target, !showsSource, self.document === document else {
                document.dropPreparedText()
                return
            }
            // Read before the keyboard goes: a caret or selection in a block is read from the block that has it.
            let place = document.renderedEditor.shownPlace()
            document.renderedEditor.releaseKeyboard()
            showsSource = true
            document.renderedEditor.resetUndo()
            if let place, let location = document.sourceLocation(of: place.position, in: place.document) {
                document.editor.select(location)
            }
            // The keyboard the rendered view let go of, or a field over it took with it (its find bar), unless something
            // that stays has it (the sidebar, a field).
            document.editor.focusIfFree()
        }
    }

    /// Opens `path` in the editor, closing the file open now first. `focusingEditor` puts the caret at its start, as for
    /// a new file.
    package func open(_ path: String, focusingEditor: Bool = false) async {
        await switchDocument(to: path, focusingEditor: focusingEditor)
    }

    /// Closes the open file. Its edits couldn't be saved when it's still open after; the window then asks whether to
    /// discard them, and to go on to move `trashing` to the Trash once they are. A switch asked for meanwhile may have
    /// opened another file, so callers check what's open now.
    package func closeOpenFile(trashing: String? = nil) async {
        await switchDocument(to: nil, focusingEditor: false, trashing: trashing)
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
    private func switchDocument(to path: String?, focusingEditor: Bool, trashing: String? = nil) async {
        switchesUnderway += 1
        defer { switchesUnderway -= 1 }
        if path != quickOpenPick {
            quickOpenPick = nil
        }
        if path != quickOpenPickAsked {
            quickOpenPickAsked = nil
        }
        switchGeneration += 1
        let generation = switchGeneration
        let previous = switching
        let task = Task {
            await previous?.value
            guard generation == switchGeneration, isActive else {
                return
            }
            await performSwitch(to: path, focusingEditor: focusingEditor, trashing: trashing)
        }
        switching = task
        await task.value
    }

    private func performSwitch(to path: String?, focusingEditor: Bool, trashing: String?) async {
        if let path, path == openFile {
            if focusingEditor {
                focusEditor()
            }
            return
        }
        guard await closeDocument(switchingTo: path, trashing: trashing), isActive, let path, let root else {
            return
        }
        openFile = path
        // iOS can end an app it launched in the background, for a push, with nobody having seen the note.
        services.workspaceState.fileOpened(path, isOpening: !services.lifecycle.isInBackground, in: workspace)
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
        document.renderedEditor.onOpenLink = { [weak self] destination in self?.openLink(destination) }
        document.allowsRemoteImages = services.workspaceState.allowsRemoteImages(path, in: workspace)
        document.renderedEditor.onBlockedRemoteImages = { [weak document] in document?.noteBlockedRemoteImages() }
        document.renderedEditor.workspaceTags = { [weak self] in self?.tagsByUse() ?? [] }
        connectEditorCommands(of: document)
        #if DEBUG
        document.renderedEditor.showsImageHandle = services.demo?.showsImageHandle == true
        let focusingEditor = focusingEditor || services.demo?.focusesEditor == true
        #endif
        document.editor.onSpellingChange = { value in settings.update { $0.checksSpelling = value } }
        document.editor.onGrammarChange = { value in settings.update { $0.checksGrammar = value } }
        document.renderedEditor.onSpellingChange = document.editor.onSpellingChange
        document.renderedEditor.onGrammarChange = document.editor.onGrammarChange
        self.document = document
        followTags(of: document)
        followTasks(of: document)
        followLock(of: document)
        followShareLock(of: document)
        followVoiceOver(in: document)
        document.needsText = showsSource
        startShowing(document)
        if focusingEditor {
            focusEditor()
        }
    }

    /// Puts the caret at the start of the open file, in whichever mode shows it.
    private func focusEditor() {
        if showsSource {
            document?.editor.focus()
        } else {
            document?.renderedEditor.placeCaretAtStart()
        }
    }

    /// Saves and lets go of the open file. Typing that lands while it saves is saved too; edits that won't save keep it
    /// open and ask whether to discard them before going to `next`, or moving `trashing` to the Trash.
    private func closeDocument(switchingTo next: String?, trashing: String?) async -> Bool {
        guard let document, let openFile else {
            return true
        }
        await finishSketch()
        autoNameTimer?.cancel()
        document.renderedEditor.finishFrontMatterInput()
        if let session = document.session {
            var released = false
            // Commits without stopping: a release that fails keeps the file open, still following its session.
            for _ in 0..<3 where !released {
                await document.commitPendingText()
                let generation = session.contentGeneration
                released = await services.sessions.release(session, by: owner)
                // Typing that landed while it saved goes round again: source mode's, still uncommitted, or the
                // rendered view's, already a new generation.
                if !released, !session.hasUncommittedEdits, session.contentGeneration == generation {
                    break
                }
            }
            // Committing may have named the file's next pause, which mustn't fall on the next file.
            autoNameTimer?.cancel()
            guard released else {
                // The sidebar goes back to the file still open, so its keys act on that, not the one asked for.
                selectedPath = openFile
                confirmation = .discardUnsavedEdits(file: openFile, then: next, trashing: trashing)
                if let next, next == quickOpenPick {
                    // Before the question shows: a sheet over a window with nothing holding the keyboard (Quick Open
                    // let go of it) gives the window's first key view the keyboard. It goes back where it was instead,
                    // unless the person put it somewhere meanwhile.
                    quickOpenPick = nil
                    quickOpenPickAsked = next
                    keyboardForPick = giveKeyboardBack()
                } else {
                    quickOpenPickAsked = nil
                    keyboardForPick = nil
                }
                return false
            }
            services.windows.sessionReleased(at: session.url)
        }
        forget(document)
        return true
    }

    /// Lets go of the open file's unsaved edits and goes where the person was headed: to `next`, or on to move
    /// `trashing` to the Trash, which those edits had kept from going.
    package func discardUnsavedEdits(then next: String?, trashing: String? = nil) async {
        // A Quick Open pick's file takes the keyboard from where the pick put it back as the question showed
        // (`keyboardForPick`), not from where the person has put it since.
        let handsOnKeyboard = next != nil && quickOpenPickAsked == next && keyboardForPick != nil
            && hostWindow?.keyboardHolder === keyboardForPick
        quickOpenPickAsked = nil
        keyboardForPick = nil
        guard let document else {
            return
        }
        if handsOnKeyboard {
            hostWindow?.dropKeyboard()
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
            if handsOnKeyboard, openFile == next {
                focusOpenFileIfFree()
            }
        } else if let trashing {
            await moveToTrash(trashing)
        }
    }

    private func forget(_ document: OpenDocument) {
        document.stop()
        guard self.document === document else {
            return
        }
        cancelImageImport()
        self.document = nil
        releaseOpenFileTags()
        // A file open in another window keeps that editor's count.
        if document.session != nil {
            releaseOpenFileTasks()
        }
        openFile = nil
        openFileRealPath = nil
        // Its marks were its session's to carry, and it may have gone meanwhile (`checkMarkedFiles()`).
        checkMarkedFiles()
    }

    // MARK: - Another window has it

    /// Brings forward the window holding the file this one can't open, or opens it here once nothing holds it.
    package func showOwningWindow() {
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
    package func fileReleased(at url: URL) {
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
        guard root != nil, let old = openFile else {
            return
        }
        guard let path = itemPath(of: url), !path.isEmpty else {
            services.workspaceState.itemRemoved(old, in: workspace)
            Task { await closeOpenFile() }
            return
        }
        moveOpenFile(to: path)
        if selectedPath == old {
            selectedPath = path
        }
        let oldRealPath = openFileRealPath
        openFileRealPath = FileTreeLister.realPath(of: url)
        services.workspaceState.itemMoved(from: old, to: path, in: workspace)
        if services.workspaceState.isPinned(path, in: workspace) {
            // The monitor's listing may have landed before the pin moved, leaving the copy on the old path.
            Task { await loadMovedOpenFile(from: old, to: path) }
        }
        services.iCloud.itemMoved(from: old, to: path, in: workspace, made: false)
        // Moved by another app too: its editor's tags and task count follow it.
        tagIndex?.itemMoved(from: old, to: path)
        openFileSummaryMoved(from: oldRealPath)
        let isOwnRename = ([old] + WorkspacePaths.ancestors(of: old)).contains(where: renamingFrom.contains)
        if !isOwnRename, (old as NSString).lastPathComponent != url.lastPathComponent {
            services.workspaceState.setAutoNamed(false, path, in: workspace)
        }
    }

    // MARK: - Acting on the file

    /// What the editor shows text with.
    package var editorSettings: AppSettings {
        services.settings.settings
    }

    /// The rendered view's look, from `editorSettings`, with its families looked up among the fonts installed now: a
    /// view that reads it builds it again as fonts are installed or removed (`InstalledFonts.generation`). Looking up a
    /// named family runs font matching, so the pane that builds it reads nothing a keystroke changes (`RenderedPane`).
    package func editorTheme(accent: PlatformColor) -> EditorTheme {
        _ = services.installedFonts.generation
        editorThemeBuilds += 1
        return EditorTheme(editorSettings, accent: accent)
    }

    /// Saves again after a failure: a deleted file by putting it back, as it can't be saved.
    package func retrySaving() async {
        if document?.session?.isDeleted == true {
            await restoreDeletedFile()
        } else {
            await saveOpenFile()
        }
    }

    /// Saves now (⌘S), with whatever was just typed.
    package func saveOpenFile() async {
        guard let document, let session = document.session else {
            return
        }
        await document.commitPendingText()
        await session.save()
    }

    /// Keeps this version over the one that changed on disk, or that went since.
    package func keepMyVersion() async {
        guard let document, let session = document.session else {
            return
        }
        guard !session.isDeleted else {
            return await restoreDeletedFile()
        }
        await document.commitPendingText()
        await session.keepMine()
    }

    /// Takes the version on disk, discarding unsaved edits. Typing not committed yet goes when the reload reaches the
    /// editor, and stays tracked if a newer change on disk turns this into another conflict first.
    package func useVersionOnDisk() async {
        guard let document, let session = document.session else {
            return
        }
        document.cancelPendingCommit()
        await session.useTheirs()
    }

    /// Writes a deleted file back where it was, and lists its folder again, which may have gone with it.
    package func restoreDeletedFile() async {
        guard let document, let session = document.session else {
            return
        }
        await document.commitPendingText()
        await session.recreate()
        if let openFile, !session.isDeleted {
            await reloadFolders(of: [], beside: openFile)
        }
    }

    /// Closes a deleted file, letting its edits go.
    package func closeDeletedFile() async {
        await discardUnsavedEdits(then: nil)
    }

    /// Why the open file's edits couldn't be saved, for the question about discarding them.
    package var unsavedReason: String {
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
