import Foundation
import MarkneatAppCore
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

    func node(at path: String) -> FileTreeNode? {
        tree?.children(of: WorkspacePaths.parent(of: path))?.first { $0.relativePath == path }
    }

    /// Creates `Untitled.md` in `folder`, or `targetFolder`, opens it with the caret in the editor, and names it after its first line
    /// as it's written (`AutoNamer`), until it's renamed by hand. With `isLocked` it's a locked note from the start, whose
    /// name would tell its text.
    package func newFile(in folder: String? = nil, isLocked: Bool = false) async {
        guard root != nil else {
            return
        }
        closeQuickOpen()
        let folder = folder ?? targetFolder
        if isLocked {
            guard await unlocksOwnNotes(to: "Unlock your notes to make another.") else {
                return
            }
        }
        guard let root else {
            return
        }
        let key = isLocked ? services.notes.key : nil
        let files = services.files
        let parent = WorkspacePaths.url(of: folder, in: root)
        do {
            let url = try await FileWork.offMain { try files.createFile(in: parent, key: key) }
            services.summaries.fileCreated(at: url)
            if isLocked {
                services.summaries.noteLocked(at: FileTreeLister.realPath(of: url))
            }
            let path = Self.join(folder, url.lastPathComponent)
            services.workspaceState.setAutoNamed(!isLocked, path, in: workspace)
            await reveal(folder: folder)
            selectedPath = path
            keepListed(path)
            await open(path, focusingEditor: true)
        } catch {
            show(WorkspaceError("Couldn't Create a File", error))
        }
    }

    /// Does what the router asks of the window once the root is listed: a file revealed or a note made before then
    /// would give way to the file the listing reveals.
    @discardableResult
    package func carryOut(_ request: WindowRequest) -> Task<Void, Never> {
        let previous = showing
        let task = Task {
            await previous?.value
            guard isActive else {
                return
            }
            switch request {
            case .select(let file), .openAlone(let file):
                await reveal(file).value
            case .newNote:
                await newFile(in: "")
            case .newICloudWorkspace:
                // One already up may hold something typed, or a command waiting on it.
                sheet = sheet ?? .newICloudWorkspace
            }
        }
        showing = task
        return task
    }

    /// Creates `untitled folder` in `folder`, or `targetFolder`, and starts renaming it.
    package func newFolder(in folder: String? = nil) async {
        guard let root else {
            return
        }
        closeQuickOpen()
        let folder = folder ?? targetFolder
        let files = services.files
        let parent = WorkspacePaths.url(of: folder, in: root)
        do {
            let url = try await FileWork.offMain { try files.createFolder(in: parent) }
            let path = Self.join(folder, url.lastPathComponent)
            await reveal(folder: folder)
            selectedPath = path
            beginRename(path)
        } catch {
            show(WorkspaceError("Couldn't Create a Folder", error))
        }
    }

    /// Starts renaming `path` in place. Auto-naming waits: it would rename the file out from under the field. The tag
    /// filters go when they don't list it, which would leave the field nowhere to show.
    package func beginRename(_ path: String) {
        guard !refusesRenamingReceived(path) else {
            return
        }
        if searchQuery.isEmpty, !tagFilters.isEmpty, filteredFile(at: path) == nil {
            clearTagFilters()
        }
        autoNameTimer?.cancel()
        renameSession += 1
        renaming = path
    }

    /// Ends an in-place rename; `name` is `nil` when it was cancelled, and one empty or unchanged once trimmed keeps the
    /// old name. A file renamed by hand stops taking its name from its first line. A field whose `session` another rename
    /// replaced still saves what was typed: on iOS, a swipe or menu that starts one doesn't end the editing first.
    package func endRename(_ path: String, to name: String?, session: Int? = nil) async {
        let isReplaced = session.map { $0 != renameSession } ?? false
        guard isReplaced || renaming == path else {
            return
        }
        if !isReplaced {
            renaming = nil
        }
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty, name != (path as NSString).lastPathComponent, !refusesRenaming(path) else {
            return
        }
        await holdingNaming(of: [path]) {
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
                    show(WorkspaceError("Couldn't Rename “\((path as NSString).lastPathComponent)”", error))
                    return nil
                }
            }
        }
    }

    /// Asks whether to move `path` to the Trash; confirming calls `moveToTrash(_:)`. Naming the open file waits for the
    /// answer when it would go too: a pause between confirming and the trash would rename it out from under the trash.
    package func confirmMoveToTrash(_ path: String) {
        if holdsOpenFile(path) {
            autoNameTimer?.cancel()
        }
        // Asking can take the keyboard from the field, which commits.
        cancelRename(within: path)
        confirmation = .moveToTrash(path)
    }

    /// Ends a rename open on `path` or inside it, as Escape would: a field committing later would rename a file that's
    /// gone.
    func cancelRename(within path: String) {
        if let renaming, renaming == path || renaming.hasPrefix(path + "/") {
            self.renaming = nil
        }
    }

    /// Whether `path` is the open file or a folder holding it.
    func holdsOpenFile(_ path: String) -> Bool {
        openFile.map { $0 == path || $0.hasPrefix(path + "/") } ?? false
    }

    /// Moves `path` to the Trash, letting go of the open file first when it's inside, and leaving the notes in it other
    /// people share with this account.
    package func moveToTrash(_ path: String) async {
        guard await unlocksToTrash(path) else {
            return
        }
        // Its confirmation asked whether to stop sharing what it holds.
        let answer = trashStopsSharing(path) == nil ? nil : services.iCloud.letTrashStopSharing(at: path, in: workspace)
        var trashed = false
        await undoably(PlatformWords.trashAction) { [self] in
            do {
                // Edits that won't save keep the open file: discarding them, should the person choose to, goes on to
                // trash it (`trashItem`).
                guard await leaveSharedNotes(at: path) else {
                    return nil
                }
                let step = try await trashItem(path, answering: answer)
                trashed = step != nil
                if let answer, trashed {
                    // Here, in the operation, so an Undo queues behind it.
                    await services.iCloud.trashed(answering: answer)
                }
                return step
            } catch {
                show(WorkspaceError(PlatformWords.trashFailure((path as NSString).lastPathComponent), error))
                return nil
            }
        }
        if let answer, !trashed {
            services.iCloud.keepAskingToStopSharing(answer)
        }
    }

    package var canReveal: Bool {
        internalID == nil || PlatformWords.showsAppFolders
    }

    package func revealInFinder(_ path: String) {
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
        let realPath = FileTreeLister.realPath(of: url)
        let renamed = try await FileWork.offMain { try files.rename(url, to: name) }
        let newPath = Self.join(WorkspacePaths.parent(of: path), renamed.lastPathComponent)
        guard newPath != path else {
            return path
        }
        naming.lastRename = (path, newPath)
        services.summaries.itemMoved(from: realPath, to: FileTreeLister.realPath(of: renamed))
        services.workspaceState.itemMoved(from: path, to: newPath, in: workspace)
        services.iCloud.itemMoved(from: path, to: newPath, in: workspace)
        tagIndex?.itemMoved(from: path, to: newPath)
        expandedFolders = Set(expandedFolders.map { Self.moved($0, from: path, to: newPath) })
        selectedPath = selectedPath.map { Self.moved($0, from: path, to: newPath) }
        renaming = renaming.map { Self.moved($0, from: path, to: newPath) }
        if let openFile {
            moveOpenFile(to: Self.moved(openFile, from: path, to: newPath))
        }
        await loadMoved(from: path, to: newPath)
        // A renamed folder's open subfolders are listed under their new paths.
        await loadTree()
        return newPath
    }

    // MARK: - Auto-naming

    /// Typing in an auto-named file renames it after its first line once typing pauses.
    package func documentTextChanged() {
        // Dictated text comes with no key press.
        services.notes.noteActivity()
        guard let openFile, services.workspaceState.isAutoNamed(openFile, in: workspace) else {
            return
        }
        autoNameTimer?.cancel()
        guard naming.holds == 0 else {
            naming.isHeldBack = true
            return
        }
        autoNameTimer = Task { [weak self, clock = services.clock] in
            do {
                try await clock.sleep(for: Self.autoNameDelay)
            } catch {
                return
            }
            // Cancelled as it fired: a later one may be in its place, or another note open.
            guard !Task.isCancelled else {
                return
            }
            self?.autoNameTimer = nil
            await self?.autoName()
        }
    }

    /// Puts away the question the window asked, unanswered, and resumes the naming `confirmMoveToTrash(_:)` held. Only
    /// here: once the trash is confirmed, the file goes.
    package func cancelConfirmation() {
        confirmation = nil
        documentTextChanged()
    }

    var asksAboutOpenFile: Bool {
        switch confirmation {
        case .moveToTrash(let path), .lockNote(let path, _, _): holdsOpenFile(path)
        default: false
        }
    }

    /// Whether the open file isn't named for now: it's being renamed by hand, asked to go to the Trash
    /// (`confirmMoveToTrash(_:)`) or to be locked, something under way goes by its name (`holdNaming()`), or it's locked,
    /// and its name would tell its text. Remembers that a hold kept it, for `releaseNaming()`.
    private func keepsOpenFileName() -> Bool {
        if naming.holds > 0 {
            naming.isHeldBack = true
        }
        return renaming != nil || asksAboutOpenFile || naming.holds > 0 || document?.session?.isProtected == true
    }

    /// Renames the open file after its first line, if it's still auto-named, nothing keeps its name
    /// (`keepsOpenFileName()`), and the line suggests another.
    func autoName() async {
        // An input method's composition keeps its text until the person picks a candidate; committing it now would
        // write the unconverted text. Naming waits for the next pause.
        guard document?.renderedEditor.isComposing != true, document?.editor.isComposing != true else {
            return
        }
        // The model, which both modes commit to; source mode's last keystrokes may still be on their way.
        await document?.commitPendingText()
        guard !keepsOpenFileName(), let openFile, let url = openFileURL,
              services.workspaceState.isAutoNamed(openFile, in: workspace), let model = document?.session?.document else {
            return
        }
        // Its links are being followed from its last name, whose listing would miss both names: it's named once that's
        // done (`finishNameFollow`).
        if let running = runningNameFollow, running.latest == url {
            running.namesAgain = true
            return
        }
        guard let proposed = AutoNamer.proposedURL(for: url, document: model) else {
            return
        }
        // Saved first: the renamed row reads its line at once, which would otherwise be of the last save.
        await document?.session?.flush()
        guard !keepsOpenFileName(), self.openFile == openFile else {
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
        // Links to it follow, as for a rename by hand (with nothing to undo), after any file operation under way. One
        // still waiting its turn takes this name too, so a title typed in pauses is followed once, from its first name
        // to its last: a link written meanwhile to a name between stays as written.
        // The latest to land there: an earlier one's file may have been renamed elsewhere since, freeing the name.
        if let waiting = waitingNameFollows.last(where: { $0.latest == url }) {
            waiting.latest = new
            return
        }
        let follow = NameFollow(first: url, latest: new)
        waitingNameFollows.append(follow)
        await serially { [self] in
            waitingNameFollows.removeAll { $0 === follow }
            // Named back as it was meanwhile: nothing moved.
            guard follow.first != follow.latest else {
                return
            }
            runningNameFollow = follow
            defer { finishNameFollow(follow) }
            // A name it took on the way (`Kyoto`, typing `Kyoto Trip`) leaves the links it took from another file as they
            // were: not this note's.
            let last = lastNameFollow?.histories(from: follow.first, operation: operationsBegun.all - 1) ?? [:]
            // The note's own links, under the name it had, and no other file's that was at this one's place.
            let earlier = LinkFollower.histories(last, movedFrom: follow.first, to: follow.latest)
            let outcome = await followLinks(from: follow.first, to: follow.latest, carried: false, leaving: earlier)
            lastNameFollow = NameFollowHistory(named: follow.latest, operation: operationsBegun.all, histories: outcome.histories)
            // The person may be composing by then, which an alert taking the keyboard would end.
            if document?.renderedEditor.isComposing != true, document?.editor.isComposing != true {
                // By the name it took, which the person sees, not the `Untitled.md` it may have been.
                reportUnrewritten([], linking: outcome.unrewritten, to: follow.latest.lastPathComponent)
            }
        }
    }

    /// Ends `follow`'s turn; a name its file was to take meanwhile (`NameFollow.namesAgain`) comes a pause later, if
    /// it's still open. Not by `autoName` itself, which waits for the turns this one holds.
    func finishNameFollow(_ follow: NameFollow) {
        runningNameFollow = nil
        // A window closing, or the app quitting, names nothing more.
        if isActive, follow.namesAgain, openFileURL == follow.latest {
            documentTextChanged()
        }
    }

    // MARK: - Helpers

    /// Expands `folder` and the folders above it unless `opening` is false, listing each.
    func reveal(folder: String, opening: Bool = true) async {
        let folders = folder.isEmpty ? [] : WorkspacePaths.ancestors(of: folder) + [folder]
        for path in folders where opening && !isExpanded(path) {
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
}

/// What an auto-named file's last follow found of the links its name took (`LinkFollower.WikiHistory`), which the next,
/// from the place it named the file, leaves.
struct NameFollowHistory {
    let named: URL
    /// Which of the window's operations it was (`OperationsBegun.all`).
    let operation: Int
    let histories: [URL: LinkFollower.WikiHistory]

    /// The histories for a follow from `place` that's the next operation after `operation`: another between (a move,
    /// or a trash of the file a link was given back to) leaves them stale.
    func histories(from place: URL, operation previous: Int) -> [URL: LinkFollower.WikiHistory]? {
        named == place && operation == previous ? histories : nil
    }
}

/// An auto-named file's rename whose links are yet to follow (`WorkspaceWindowModel.autoName`): from its name when the
/// follow was queued to its latest.
final class NameFollow {
    let first: URL
    var latest: URL
    /// Whether its file was to take another name while it ran (`WorkspaceWindowModel.finishNameFollow`).
    var namesAgain = false

    init(first: URL, latest: URL) {
        self.first = first
        self.latest = latest
    }
}

/// The workspace changing on disk, as its monitor reports.
extension WorkspaceWindowModel {
    func filesChanged(_ events: [WorkspaceFileEvent]) {
        if let fileIndex {
            tagIndex?.filesChanged(events, in: fileIndex)
        }
        updateFileIndex(for: events)
        services.summaries.filesChanged(events)
        forgetLockedMatches(after: events)
        if events.contains(where: { !$0.flags.isDisjoint(with: [.removed, .renamed, .mustRescan, .rootChanged]) }) {
            checkMarkedFiles()
        }
        if let tree {
            for folder in tree.foldersAffected(by: events) {
                Task { await load(folder) }
            }
        }
        if let openFileRealPath, events.contains(where: { $0.path == openFileRealPath }), let session = document?.session {
            // Writers that skip file coordination never reach the presenter.
            Task { await session.checkDisk() }
        }
    }
}
