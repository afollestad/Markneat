import AppKit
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
/// other way, and how many operations through `serially` had begun then (`OperationsBegun.serial`): another since, an
/// auto-name's follow say, leaves them stale.
struct StepHistories {
    var histories: [URL: LinkFollower.WikiHistory] = [:]
    var operation = -1

    /// The histories, for a step with no operation through `serially` begun since them.
    func fresh(at operation: Int) -> [URL: LinkFollower.WikiHistory] {
        self.operation == operation ? histories : [:]
    }
}

/// One step of the sidebar's file undo: running it does what it's for, and gives back the step that does it the other
/// way (`WorkspaceWindowModel.registerFileUndo(_:)`).
@MainActor
final class FileUndoStep {
    /// Its name in Edit ▸ Undo and Redo: "Move", "Rename".
    let name: String
    /// `nil` until what it undoes is done: an operation's step goes on as it's asked for, and a step's way back as the
    /// step runs, so each lands where the undo manager expects (`runFileUndo(_:)`).
    var run: ((WorkspaceWindowModel) async throws -> FileUndoStep)?
    /// When it went on the undo manager, counting every file step (`WorkspaceWindowModel.fileUndoCount`).
    var registeredAt = 0
    /// Whether it was taken off for a step after it that couldn't be done, which it may rely on: one already under way
    /// stops (`dropAllFileUndo(through:)`).
    var isDropped = false

    init(_ name: String, run: ((WorkspaceWindowModel) async throws -> FileUndoStep)? = nil) {
        self.name = name
        self.run = run
    }
}

/// A step that failed with its alert already shown (`performTransfer`'s, a question about unsaved edits), which
/// undoing doesn't show again.
struct FileUndoReported: Error {}

/// Undo and redo for the sidebar's renames, moves to the Trash, moves, and copies, on the window's undo manager: Edit ▸
/// Undo reaches it while the sidebar has the keyboard, the editor's views keeping their own, and it goes with the window.
/// Each operation, and each undo, runs after the one before (`serially`), since one planned while another runs would
/// read paths the other is changing.
extension WorkspaceWindowModel {
    /// The undo manager the sidebar's file operations register on: the window's, which Edit ▸ Undo reaches while the
    /// sidebar has the keyboard; tests, with no window, hand in one of their own.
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

    /// Does `operation`, asked for now, through `serially`: its step goes on the undo manager at once, so an undo pressed
    /// while it runs undoes it rather than the one before, and learns what to do once the operation gives it a step
    /// back (`nil`, as when nothing went, takes it off). Going on, like any new step, it ends what Redo held, even for an
    /// operation that then does nothing.
    func undoably(_ name: String, _ operation: @escaping () async -> FileUndoStep?) async {
        let step = FileUndoStep(name)
        registerFileUndo(step)
        await serially { [self] in
            guard let done = await operation() else {
                dropFileUndo(step)
                return
            }
            step.run = done.run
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

    /// Takes `step` off the undo manager.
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
    /// on the stack across; it learns what to do once `step` is done, which it waits for, as every step runs serially.
    /// A step that can't be done leaves its alert, and the window's file steps go (`dropAllFileUndo`).
    private func runFileUndo(_ step: FileUndoStep) {
        let undoing = fileUndoManager?.isUndoing != false
        let back = FileUndoStep(step.name)
        registerFileUndo(back)
        // In the chain now, as it's pressed, so it runs in the order the undo manager has it.
        let previous = transferring
        let task = Task { [self] in
            await previous?.value
            operationsBegun.all += 1
            // What it undoes never went, or a step before it failed meanwhile.
            guard isActive, !step.isDropped, let run = step.run else {
                dropFileUndo(back)
                return
            }
            do {
                back.run = try await run(self).run
            } catch is CancellationError {
                // Stopped by its Cancel before anything went (a redone copy, `performTransfer`), it leaves things as
                // they were, which the steps before it still undo; only its own undo goes.
                dropFileUndo(back)
            } catch {
                dropAllFileUndo(through: back.registeredAt)
                if !(error is FileUndoReported) {
                    self.error = WorkspaceError("Couldn't \(undoing ? "Undo" : "Redo") \(step.name)", error)
                }
            }
        }
        transferring = task
        lastFileUndo = task
    }

    // MARK: - Rename

    /// The step that renames `path` to `name`, auto-named or not; refused once another item is there. Undoing a rename,
    /// it puts back the links that followed it (`followed`); redoing one (`nil`), they follow it again, leaving what the
    /// undo found its name took (`leaving`).
    func renameStep(
        _ path: String,
        back name: String,
        autoNamed: Bool,
        followed: [LinkFollower.FollowedNote]?,
        leaving carried: StepHistories = StepHistories()
    ) -> FileUndoStep {
        let identity = (try? place(of: path)).flatMap(FileIdentity.init(of:))
        return FileUndoStep("Rename") { model in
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
    /// (`LinkFollower`), the workspace's open notes saved first. `carried` for a move, whose notes the move rewrote
    /// itself. A note open in an editor takes the rewrite as a reload, or merged into what's typed since, so its editor's
    /// Undo starts over there, as for any change on disk. `leaving` what an earlier follow of the item, to `old`, found
    /// its name took (`LinkFollower.WikiHistory`); counting each note on `progress`, which a move's sheet shows.
    func followLinks(
        from old: URL,
        to new: URL,
        carried: Bool,
        leaving histories: [URL: LinkFollower.WikiHistory] = [:],
        progress: CopyProgress? = nil
    ) async -> LinkFollower.Outcome {
        guard let root else {
            return LinkFollower.Outcome()
        }
        await saveOpenNotes()
        // Walked afresh, not the window's list (`fileIndex`), which lags the disk by a moment: a note written just
        // before would be missed.
        let notes = await WorkspaceFileIndex.crawl(root).files.map { WorkspacePaths.url(of: $0, in: root) }
        let rewrites = services.sessions.rewrites
        return await Self.onFileQueue {
            LinkFollower.follow(
                from: old, to: new, in: notes, carried: carried, rewrites: rewrites, root: root, leaving: histories, progress: progress
            )
        }
    }

    /// Puts back the links that followed an item from `old` to `new`, once it's back at `old`, the open notes saved
    /// first; returns what `LinkFollower.undoing` does: the notes still leading to `new`, and what its follow back found.
    func undoFollowed(_ followed: [LinkFollower.FollowedNote], from old: URL, to new: URL) async -> LinkFollower.Undone {
        guard !followed.isEmpty else {
            return LinkFollower.Undone()
        }
        await saveOpenNotes()
        let rewrites = services.sessions.rewrites
        let root = root
        return await Self.onFileQueue { LinkFollower.undoing(followed, from: old, to: new, rewrites: rewrites, root: root) }
    }

    /// Runs `work`, which reads many of the workspace's notes, on a dispatch queue rather than as a task: a read stuck on
    /// a slow volume holds its thread, and Swift's shared ones are few (`Sources/MarkneatKit/AGENTS.md`).
    static func onFileQueue<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: work())
            }
        }
    }

    /// `onFileQueue`, for `work` that throws.
    static func onFileQueue<Result: Sendable>(_ work: @escaping @Sendable () throws -> Result) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Swift.Result { try work() })
            }
        }
    }

    // MARK: - Move to Trash

    /// Moves `path` to the Trash, letting go of the open file first when it's inside; the step that puts it back, or
    /// `nil` when there's none: edits that won't save keep the open file (the window asks whether to discard them and go
    /// on, `closeOpenFile(trashing:)`), or the Trash didn't say where it went. With `expecting`, only that very item.
    func trashItem(_ path: String, expecting identity: FileIdentity? = nil) async throws -> FileUndoStep? {
        await settleSwitching()
        let url = try place(of: path)
        guard identity?.isSame(as: FileIdentity(of: url)) != false else {
            throw FileUndoError.gone(url)
        }
        func holdsOpenFile() -> Bool {
            openFile.map { $0 == path || $0.hasPrefix(path + "/") } ?? false
        }
        if holdsOpenFile() {
            await closeOpenFile(trashing: path)
            guard !holdsOpenFile() else {
                return nil
            }
        }
        let files = services.files
        let marks = services.workspaceState.marks(within: path, in: workspace)
        let trashed = try await Self.offMain { try files.moveToTrash(url) }
        forgetItem(path)
        await load(WorkspacePaths.parent(of: path))
        return trashed.map { trashed in
            FileUndoStep("Move to Trash") { model in
                try await model.putBack(trashed, at: path, marks: marks)
            }
        }
    }

    /// Puts `trashed` back at `path`, with what this Mac remembered of it; the step that moves it to the Trash again.
    private func putBack(_ trashed: TrashedItem, at path: String, marks: ItemMarks) async throws -> FileUndoStep {
        let url = try place(of: path)
        let files = services.files
        try await Self.offMain { try files.putBack(trashed, to: url) }
        await cameBack(path, marks: marks)
        let identity = FileIdentity(of: url)
        return FileUndoStep("Move to Trash") { model in
            guard let step = try await model.trashItem(path, expecting: identity) else {
                throw FileUndoReported()
            }
            return step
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
        return FileUndoStep(copying ? "Copy" : "Move") { model in
            // What the redo before found, each note where it is once the item went back, and what this undo finds.
            var found = LinkFollower.histories(carried.fresh(at: model.operationsBegun.serial), movedFrom: undo.destination, to: undo.item)
            found.merge(try await model.undoTransfer(undo, of: path, marks: marks, followed: followed)) { $1 }
            let leaving = StepHistories(histories: found, operation: model.operationsBegun.serial)
            return FileUndoStep(copying ? "Copy" : "Move") { model in
                let shown = model.error?.id
                let found = leaving.fresh(at: model.operationsBegun.serial)
                guard let step = try await model.performTransfer(path, to: destination, copying: copying, leaving: found, landings: landings) else {
                    // One refused before it moved anything has said nothing, as a destination that's gone, unless it
                    // asked about the open file's unsaved edits.
                    let said = model.error?.id != shown || model.confirmation != nil
                    throw said ? FileUndoReported() : FileUndoError.gone(try model.place(of: path))
                }
                return step
            }
        }
    }

    /// Undoes a transfer of `path` that `undo` describes. What landed here is saved first if it's open, as for a move; a
    /// copy that goes is let go of, and a note open through a link that moves back reopens where it is then. Edits that
    /// won't save keep everything as it is.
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
        // A rename open on what goes back ends first, as one does for a move.
        if let landed, let renaming, renaming == landed || renaming.hasPrefix(landed + "/") {
            self.renaming = nil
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
            // On a dispatch queue: putting a moved note's wiki links back reads the workspace.
            unrestored = try await Self.onFileQueue { try files.undo(undo, rewrites: rewrites) }
        } catch {
            // Refused, everything stays where it is: the note closed for it opens again, unless another was opened meanwhile.
            if let closing, openFile == nil {
                selectedPath = closing
                await open(closing)
            }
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
            parts.append("Links or images in \(Self.names(moved)) may not lead where they did before the move: they, or the images "
                + "they show, changed as it went back. Check them, and the images beside where they were.")
        }
        if !linking.isEmpty {
            parts.append("Links in \(Self.names(linking)) still lead to where “\(item)” was before the undo: they changed, or went, "
                + "as it was undone, or another file shares the name. Check them.")
        }
        guard !parts.isEmpty else {
            return
        }
        error = WorkspaceError("Some Links Weren't Put Back", message: parts.joined(separator: " "))
    }

    // MARK: - Bookkeeping

    /// Saves the open notes at or inside `places` (this workspace, by default), what an editor holds uncommitted too, so
    /// what's read on disk is what shows; others' wait for nothing here (a save to a volume gone quiet). An input
    /// method's composition stays as it is, unsaved: the person may be composing as an operation's turn comes, and a
    /// note holding one takes a rewrite as a conflict.
    func saveOpenNotes(within places: [URL]? = nil) async {
        guard let places = places ?? root.map({ [$0] }) else {
            return
        }
        // This window's note, and another's by where it is, as a workspace can hold another's folder: asked only of one
        // with typing to commit, as it reads the disk (off the main actor).
        let others = services.windows.models.filter { $0 !== self && $0.document?.session?.hasUncommittedEdits == true }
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
    func place(of path: String) throws -> URL {
        guard let root else {
            throw CocoaError(.fileNoSuchFile)
        }
        return WorkspacePaths.url(of: path, in: root)
    }

    /// Forgets `path`, gone from this workspace: what this Mac remembered of it, and the sidebar's hold on it.
    func forgetItem(_ path: String) {
        services.workspaceState.itemRemoved(path, in: workspace)
        expandedFolders = expandedFolders.filter { $0 != path && !$0.hasPrefix(path + "/") }
        persistExpandedFolders()
        if let selectedPath, selectedPath == path || selectedPath.hasPrefix(path + "/") {
            self.selectedPath = nil
        }
    }

    /// `path` came back into this workspace: what this Mac remembered of it comes back too, and the sidebar shows it.
    private func cameBack(_ path: String, marks: ItemMarks) async {
        services.workspaceState.restore(marks, in: workspace)
        expandedFolders.formUnion(marks.expanded)
        persistExpandedFolders()
        await reveal(folder: WorkspacePaths.parent(of: path))
        selectedPath = path
        await loadTree()
    }
}
