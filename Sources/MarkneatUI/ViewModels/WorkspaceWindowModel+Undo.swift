import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit

/// How many file operations a window has begun: every one, undos and redos included (`all`), which an auto-name chain's
/// findings go stale by (`NameFollowHistory`); and those through `serially` alone (`serial`), which an undo's findings go
/// stale by (`StepHistories`), as another entry's undo and redo between it and its redo cancel out, and a new operation
/// with a step of its own clears Redo.
struct OperationsBegun {
    var all = 0
    var serial = 0
}

/// What an undo or redo's link follow found of wiki links (`LinkFollower.WikiHistory`), for the step that does it the
/// other way, and `OperationsBegun.serial` then: another operation since, an auto-name's follow say, leaves them stale.
struct StepHistories {
    var histories: [URL: LinkFollower.WikiHistory] = [:]
    var operation = -1

    func fresh(at operation: Int) -> [URL: LinkFollower.WikiHistory] {
        self.operation == operation ? histories : [:]
    }
}

/// One step of the sidebar's file undo: running it does what it's for, and gives back the step that does it the other
/// way (`WorkspaceWindowModel.registerFileUndo(_:)`).
@MainActor
final class FileUndoStep {
    /// Its name in Edit ▸ Undo and Redo.
    let name: String
    /// `nil` until what it undoes is done (`undoably`, `runFileUndo(_:)`).
    var run: ((WorkspaceWindowModel) async throws -> FileUndoStep)?
    /// When it went on the undo manager, counting every file step (`WorkspaceWindowModel.fileUndoCount`).
    var registeredAt = 0
    /// Whether `dropAllFileUndo(through:)` took it off, which stops one already under way.
    var isDropped = false
    /// The step this one, its other way, goes back to instead of running: that one couldn't be done yet.
    var retried: FileUndoStep?
    /// The notes it can't be done without reading (`WorkspaceWindowModel.checkUnlocked(_:whileClosing:)`).
    var notes: [URL]

    init(_ name: String, notes: [URL] = [], run: ((WorkspaceWindowModel) async throws -> FileUndoStep)? = nil) {
        self.name = name
        self.notes = notes
        self.run = run
    }
}

/// A step that failed with its alert already shown, which undoing doesn't show again.
struct FileUndoReported: Error {}

/// Undo and redo for the sidebar's file operations, on the window's undo manager: Edit ▸ Undo reaches it while the
/// sidebar has the keyboard, the editor's views keeping their own, and it goes with the window. Each operation, and
/// each undo, runs after the one before (`serially`), since one planned while another runs would read paths the other
/// is changing.
extension WorkspaceWindowModel {
    /// The window's; tests, with no window, hand in one of their own (`undoManagerOverride`).
    var fileUndoManager: UndoManager? {
        undoManagerOverride ?? hostWindow?.undoManager
    }

    /// Runs `work` once every file operation and undo asked for before it is done.
    func serially(_ work: @escaping () async -> Void) async {
        let previous = transferring
        let task = Task {
            await previous?.value
            operationsBegun.all += 1
            operationsBegun.serial += 1
            await work()
        }
        transferring = task
        await task.value
    }

    /// Does `operation` through `serially`. Its step goes on the undo manager at once, so an undo pressed while it runs
    /// undoes it rather than the one before, and learns what to do once the operation gives a step back (`nil` takes it
    /// off). Going on, it ends what Redo held, even for an operation that then does nothing.
    func undoably(_ name: String, _ operation: @escaping () async -> FileUndoStep?) async {
        let step = FileUndoStep(name)
        registerFileUndo(step)
        await serially { [self] in
            guard let done = await operation() else {
                dropFileUndo(step)
                return
            }
            step.run = done.run
            step.notes = done.notes
        }
    }

    /// Puts `step` on the window's undo manager, under its name; none once the window is closing.
    func registerFileUndo(_ step: FileUndoStep) {
        guard isActive, let manager = fileUndoManager else {
            return
        }
        manager.registerUndo(withTarget: step) { [weak self, step] _ in
            self?.runFileUndo(step)
        }
        manager.setActionName(step.name)
        fileUndoCount += 1
        step.registeredAt = fileUndoCount
        fileUndoSteps.add(step)
    }

    func dropFileUndo(_ step: FileUndoStep) {
        fileUndoManager?.removeAllActions(withTarget: step)
    }

    /// Takes the window's file steps registered by `last` off the undo manager, and stops those already under way: the
    /// steps before one that couldn't be done may rely on it, while ones asked for since don't.
    func dropAllFileUndo(through last: Int = .max) {
        for step in fileUndoSteps.allObjects where step.registeredAt <= last {
            step.isDropped = true
            dropFileUndo(step)
            fileUndoSteps.remove(step)
        }
    }

    /// Runs `step`, an undo or a redo. The step back goes on at once, while the manager is undoing or redoing, so it lands
    /// on the stack across; it learns what to do once `step` is done. A step that can't be done leaves its alert, and the
    /// window's file steps go (`dropAllFileUndo`).
    private func runFileUndo(_ step: FileUndoStep) {
        if let retried = step.retried {
            registerFileUndo(retried)
            return
        }
        let undoing = fileUndoManager?.isUndoing != false
        let back = FileUndoStep(step.name)
        registerFileUndo(back)
        // In the chain now, as it's pressed, so it runs in the order the undo manager has it.
        let previous = transferring
        // A lock under way waits only for what it found in the chain.
        let isWaitedFor = !services.noteKeys.isClosing
        let task = Task { [self] in
            await previous?.value
            operationsBegun.all += 1
            // What it undoes never went, or a step before it failed meanwhile.
            guard isActive, !step.isDropped, let run = step.run else {
                dropFileUndo(back)
                return
            }
            do {
                try await checkUnlocked(step, whileClosing: isWaitedFor)
                let done = try await run(self)
                back.run = done.run
                back.notes = done.notes
            } catch is CancellationError {
                // Stopped by its Cancel before anything went (a redone copy, `performTransfer`), it leaves things as
                // they were, which the steps before it still undo; only its own undo goes.
                dropFileUndo(back)
            } catch {
                if case FileUndoError.locked = error, putBack(step, over: back, undoing: undoing) {
                    // Done once its note is unlocked, with those before it.
                } else {
                    dropAllFileUndo(through: back.registeredAt)
                }
                if !(error is FileUndoReported) {
                    show(WorkspaceError("Couldn't \(undoing ? "Undo" : "Redo") \(step.name)", error))
                }
            }
        }
        transferring = task
        lastFileUndo = task
    }

    // MARK: - Rename

    /// The step that renames `path` to `name`; refused once another item is there. Undoing a rename, it puts back the
    /// links that followed it (`followed`); redoing one (`nil`), they follow it again, leaving what the undo found its
    /// name took (`leaving`).
    func renameStep(
        _ path: String,
        back name: String,
        autoNamed: Bool,
        followed: [LinkFollower.FollowedNote]?,
        leaving carried: StepHistories = StepHistories()
    ) -> FileUndoStep {
        let identity = (try? place(of: path)).flatMap(FileIdentity.init(of:))
        return FileUndoStep("Rename", notes: followed?.map(\.url) ?? []) { model in
            let url = try model.place(of: path)
            guard identity?.isSame(as: FileIdentity(of: url)) != false else {
                throw FileUndoError.gone(url)
            }
            let state = model.services.workspaceState
            let wasAutoNamed = state.isAutoNamed(path, in: model.workspace)
            let renamed = try await model.rename(path, to: name)
            state.setAutoNamed(autoNamed, renamed, in: model.workspace)
            let renamedURL = try model.place(of: renamed)
            var next: [LinkFollower.FollowedNote]?
            // What the step before found, each note where it is now, carried on through undos and redos run one after
            // another.
            var found = LinkFollower.histories(carried.fresh(at: model.operationsBegun.serial), movedFrom: url, to: renamedURL)
            if let followed {
                // The rename it undoes went from here (`renamedURL`) to where it's leaving (`url`).
                let undone = await model.undoFollowed(followed, from: renamedURL, to: url)
                model.reportUnrestored([], linking: undone.unrestored, to: url.lastPathComponent)
                found.merge(undone.histories) { $1 }
            } else {
                let follow = await model.followLinks(from: url, to: renamedURL, carried: false, leaving: found)
                model.reportUnrewritten([], linking: follow.unrewritten, to: url.lastPathComponent)
                next = follow.followed
                // A note it read again is as it found it now.
                found.merge(follow.histories) { $1 }
            }
            let back = (path as NSString).lastPathComponent
            let leaving = StepHistories(histories: found, operation: model.operationsBegun.serial)
            return model.renameStep(renamed, back: back, autoNamed: wasAutoNamed, followed: next, leaving: leaving)
        }
    }

    /// Points the links of this workspace's notes that led to `old` at `new`, once it moved or was renamed there
    /// (`LinkFollower`), the open notes saved first. `carried` for a move, whose notes the move rewrote itself; `leaving`
    /// what an earlier follow of the item, to `old`, found its name took. A note open in an editor takes the rewrite as a
    /// reload, or merged into what's typed since, so its editor's Undo starts over there, as for any change on disk.
    func followLinks(
        from old: URL,
        to new: URL,
        carried: Bool,
        leaving histories: [URL: LinkFollower.WikiHistory] = [:],
        progress: CopyProgress? = nil
    ) async -> LinkFollower.Outcome {
        guard let root, let notes = await notesToFollowLinksIn(from: old, to: new) else {
            return LinkFollower.Outcome()
        }
        return await services.followLinks(
            from: old, to: new, in: notes, root: root, carried: carried, leaving: histories, progress: progress
        )
    }

    /// Puts back the links that followed an item from `old` to `new`, once it's back at `old`, the open notes saved
    /// first (`LinkFollower.undoing`).
    func undoFollowed(_ followed: [LinkFollower.FollowedNote], from old: URL, to new: URL) async -> LinkFollower.Undone {
        guard !followed.isEmpty else {
            return LinkFollower.Undone()
        }
        await saveOpenNotes()
        let rewrites = services.sessions.rewrites
        let root = root
        return await FileWork.onQueue { LinkFollower.undoing(followed, from: old, to: new, rewrites: rewrites, root: root) }
    }

    // MARK: - Move to Trash

    /// Moves `path` to the Trash, letting go of the open file first when it's inside; the step that puts it back, or
    /// `nil` when there's none: edits that won't save keep the open file (`closeOpenFile(trashing:)` asks about them), or
    /// the Trash didn't say where it went. With `expecting`, only that very item; its step takes back `answer`.
    func trashItem(
        _ path: String, expecting identity: FileIdentity? = nil, answering answer: StopSharingAnswer? = nil
    ) async throws -> FileUndoStep? {
        await settleSwitching()
        let url = try place(of: path)
        guard identity?.isSame(as: FileIdentity(of: url)) != false else {
            throw FileUndoError.gone(url)
        }
        if holdsOpenFile(path) {
            await closeOpenFile(trashing: path)
            guard !holdsOpenFile(path) else {
                return nil
            }
        }
        let unsaved = await saveOpenNotes(beforeMoving: url)
        let files = services.files
        let root = root
        let marks = services.workspaceState.marks(within: path, in: workspace)
        let realPath = FileTreeLister.realPath(of: url)
        // Finding a note's own images reads the workspace's notes (`FileWork.onQueue`).
        let trashed = try await FileWork.onQueue { try files.moveToTrash(url, root: root, unsaved: unsaved) }
        services.summaries.itemTrashed(at: realPath)
        forgetItem(path)
        await reloadFolders(of: trashed.map { Array($0.companions.keys) } ?? [], beside: path)
        return trashed.map { trashed in
            FileUndoStep(PlatformWords.trashAction) { model in
                try await model.putBack(trashed, at: path, marks: marks, answer: answer)
            }
        }
    }

    /// Puts `trashed` back at `path`, with what this Mac remembered of it; the step that moves it to the Trash again.
    private func putBack(_ trashed: TrashedItem, at path: String, marks: ItemMarks, answer: StopSharingAnswer?) async throws -> FileUndoStep {
        let url = try place(of: path)
        let files = services.files
        let restored = try await FileWork.offMain { try files.putBack(trashed, to: url) }
        if !restored.isRewritten {
            report(.imagesRenamed(in: url))
        }
        if let answer {
            services.iCloud.keepAskingToStopSharing(answer)
        }
        services.summaries.itemPutBack(at: FileTreeLister.realPath(of: url))
        await cameBack(path, marks: marks)
        await reloadFolders(of: Array(trashed.companions.keys), beside: path)
        let identity = FileIdentity(of: url)
        // Its images went, so it was read.
        return FileUndoStep(PlatformWords.trashAction, notes: trashed.companions.isEmpty ? [] : [url]) { model in
            let sharing = model.services.iCloud
            let again = answer.flatMap(sharing.letTrashStopSharing(again:))
            let step: FileUndoStep?
            do {
                step = try await model.trashItem(path, expecting: identity, answering: again)
            } catch {
                again.map(sharing.keepAskingToStopSharing)
                throw error
            }
            guard let step else {
                again.map(sharing.keepAskingToStopSharing)
                throw FileUndoReported()
            }
            if let again {
                await sharing.trashed(answering: again)
            }
            return step
        }
    }

    /// Lists again each folder down to the note at `path` and its `companions`, by their paths from its folder, which
    /// went or came back with it: the sidebar lets go of those they emptied, and shows those made for them. Paths, not
    /// URLs, which `itemPath(of:)` resolves out of a folder linked in.
    package func reloadFolders(of companions: [String], beside path: String) async {
        let paths = [path] + companions.map { Self.join(WorkspacePaths.parent(of: path), $0) }
        for folder in [""] + Set(paths.flatMap(WorkspacePaths.ancestors(of:))).sorted() {
            await load(folder)
        }
    }

    // MARK: - Move and copy

    /// The step that undoes a transfer of `path` to `destination`: a move goes back, a copy to the Trash.
    func transferUndoStep(
        _ undo: AssetAwareMover.Undo,
        of path: String,
        to destination: TransferDestination.Place,
        marks: ItemMarks?,
        followed: [LinkFollower.FollowedNote],
        leaving carried: StepHistories = StepHistories(),
        landings: DropLandings? = nil
    ) -> FileUndoStep {
        let copying = undo.mode == .copy
        return FileUndoStep(copying ? "Copy" : "Move", notes: undo.readNotes + followed.map(\.url)) { model in
            // What the redo before found, each note where it is once the item went back, and what this undo finds.
            var found = LinkFollower.histories(carried.fresh(at: model.operationsBegun.serial), movedFrom: undo.destination, to: undo.item)
            let access = model.access(to: destination)
            defer { withExtendedLifetime(access) {} }
            found.merge(try await model.undoTransfer(undo, of: path, marks: marks, followed: followed)) { $1 }
            let leaving = StepHistories(histories: found, operation: model.operationsBegun.serial)
            // One that went locked goes locked again.
            let notes = undo.landedLocked ? [] : [undo.item]
            return model.redoTransferStep(of: path, to: destination, copying: copying, reading: notes, leaving: leaving, landings: landings)
        }
    }

    /// Undoes the transfer of `path` that `undo` describes. A copy that goes is let go of, and a note open through a link
    /// that moves back reopens where it is then. Edits that won't save keep everything as it is.
    private func undoTransfer(
        _ undo: AssetAwareMover.Undo,
        of path: String,
        marks: ItemMarks?,
        followed: [LinkFollower.FollowedNote]
    ) async throws -> [URL: LinkFollower.WikiHistory] {
        _ = try place(of: path)
        await settleSwitching()
        // What's typed but unsaved reaches the disk first, where the undo reads what notes show: here, and in the folder
        // it landed in, in another workspace too, whose notes beside it may show the image copies it made.
        await saveOpenNotes(within: (root.map { [$0] } ?? []) + [undo.destination.deletingLastPathComponent()])
        let landed = itemPath(of: undo.destination)
        if let landed {
            cancelRename(within: landed)
        }
        let isLink = (try? undo.destination.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        let reopening = isLink && undo.mode == .move
            ? openFile.flatMap { open in landed.flatMap { open == $0 || open.hasPrefix($0 + "/") ? open : nil } } : nil
        let leaving = undo.mode == .copy || reopening != nil
        let closing = leaving ? openFile.flatMap { open in landed.flatMap { open == $0 || open.hasPrefix($0 + "/") ? open : nil } } : nil
        if let landed, !(await settleOpenFile(within: landed, leaving: leaving)) {
            throw FileUndoReported()
        }
        let files = services.files
        renamingFrom.insert(landed ?? path)
        defer { renamingFrom.remove(landed ?? path) }
        let rewrites = services.sessions.rewrites
        var unrestored: [URL]
        do {
            // Putting a moved note's wiki links back reads the workspace (`FileWork.onQueue`).
            unrestored = try await FileWork.onQueue { try files.undo(undo, rewrites: rewrites) }
        } catch {
            // Refused, everything stays where it is.
            await reopen(closing)
            throw error
        }
        switch (undo.mode, landed) {
        case (.copy, let landed?):
            forgetItem(landed)
            await load(WorkspacePaths.parent(of: landed))
        case (.copy, nil):
            break
        case (.move, let landed?):
            await landedHere(landed, at: path, copying: false)
        case (.move, nil):
            if let root {
                summariesFollow(from: undo.destination, to: WorkspacePaths.url(of: path, in: root))
            }
            await cameBack(path, marks: marks ?? .nothing)
        }
        // The links that followed it go back too, once it's back.
        let linking = await undoFollowed(followed, from: undo.item, to: undo.destination)
        if let reopening, let landed, openFile == nil {
            let reopened = Self.moved(reopening, from: landed, to: path)
            selectedPath = reopened
            await open(reopened)
        }
        reportUnrestored(unrestored, linking: linking.unrestored, to: undo.destination.lastPathComponent)
        return linking.histories
    }

    /// Says which notes an undo couldn't put back: `moved` ones that went back with the item, and `linking` ones
    /// elsewhere whose links still lead to `item`, as named before the undo (`LinkFollower.undo`).
    func reportUnrestored(_ moved: [URL], linking: [URL] = [], to item: String) {
        var parts: [String] = []
        if !moved.isEmpty {
            parts.append("Links or images in \(WorkspaceError.names(moved)) may not lead where they did before the move: they, or the images "
                + "they show, changed as it went back. Check them, and the images beside where they were.")
        }
        if !linking.isEmpty {
            parts.append("Links in \(WorkspaceError.names(linking)) still lead to where “\(item)” was before the undo: they changed, or went, "
                + "as it was undone, or another file shares the name. Check them.")
        }
        guard !parts.isEmpty else {
            return
        }
        report(WorkspaceError("Some Links Weren't Put Back", message: parts.joined(separator: " "), isNotice: true))
    }

    // MARK: - Bookkeeping

    /// Saves the open notes at or inside `places` (this workspace, by default), what an editor holds uncommitted too, so
    /// what's read on disk is what shows; others' wait for nothing here (a save to a volume gone quiet). An input
    /// method's composition stays unsaved: the person may be composing as an operation's turn comes, and a note holding
    /// one takes a rewrite as a conflict.
    package func saveOpenNotes(within places: [URL]? = nil) async {
        guard let places = places ?? root.map({ [$0] }) else {
            return
        }
        // This window's note, and another's by where it is, as a workspace can hold another's folder: asked only of one
        // with typing to commit, as it reads the disk (off the main actor).
        let others = services.windows.windowModels.filter { $0 !== self && $0.document?.session?.hasUncommittedEdits == true }
        let here = await DocumentSessionRegistry.whichAreAt(others.compactMap { $0.document?.session?.url }, orWithin: places)
        for model in [self] + zip(others, here).filter(\.1).map(\.0) {
            await model.document?.commitPendingText(finishingCompositions: false)
        }
        for place in places {
            await services.sessions.flush(within: place)
        }
    }

    /// Waits for the file switches under way: one may be about to open the item an operation works on, or leave it, so
    /// what's open is what's checked; and closing the open file for it mustn't take the place of a switch asked for first.
    func settleSwitching() async {
        while let latest = switching {
            await latest.value
            if switching == latest {
                break
            }
        }
    }

    /// Where `path` is on disk; refused once the workspace's folder is gone.
    package func place(of path: String) throws -> URL {
        guard let root else {
            throw CocoaError(.fileNoSuchFile)
        }
        return WorkspacePaths.url(of: path, in: root)
    }

    /// Forgets `path`, gone from this workspace: what this Mac remembered of it, and the sidebar's hold on it.
    func forgetItem(_ path: String) {
        services.workspaceState.itemRemoved(path, in: workspace)
        tagIndex?.itemRemoved(path)
        expandedFolders = expandedFolders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        persistExpandedFolders()
        if let selectedPath, selectedPath == path || selectedPath.hasPrefix(path + "/") {
            self.selectedPath = nil
        }
    }

    /// `path` came back into this workspace: what this Mac remembered of it comes back too, and the sidebar selects it,
    /// opening a note as a click would; selected alone, the iPhone would show its detail with nothing open.
    package func cameBack(_ path: String, marks: ItemMarks) async {
        services.workspaceState.restore(marks, in: workspace)
        // A file index that never heard it go lists it still, and won't tell the tag index it's back.
        tagIndex?.itemsCameBack(fileIndex?.files.filter { $0 == path || $0.hasPrefix(path + "/") } ?? [])
        expandedFolders.formUnion(marks.expanded)
        persistExpandedFolders()
        // A pinned note shows in the Pinned section instead.
        await reveal(folder: WorkspacePaths.parent(of: path), opening: !services.workspaceState.isPinned(path, in: workspace))
        selectedPath = path
        await loadTree()
        if let url = try? place(of: path), MarkdownFileTypes.isMarkdownFile(at: url) {
            await open(path)
        }
    }
}
