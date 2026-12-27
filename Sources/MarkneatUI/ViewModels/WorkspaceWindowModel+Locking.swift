import Foundation
import MarkneatAppCore
import MarkneatKit
import Observation

/// Locking notes with the account's password and unlocking them (`NotesLockService`), and asking for the password before
/// what needs it.
extension WorkspaceWindowModel {
    /// Counts VoiceOver reading `document` as using the notes, so they don't lock partway.
    func followVoiceOver(in document: OpenDocument) {
        let onVoiceOverRead: () -> Void = { [notes = services.notes] in notes.noteActivity() }
        document.editor.onVoiceOverRead = onVoiceOverRead
        document.renderedEditor.onVoiceOverRead = onVoiceOverRead
    }

    // MARK: - Commands

    package func isLocked(_ path: String) -> Bool {
        if path == openFile, let session = document?.session, session.phase == .ready || session.phase == .locked {
            return session.isProtected
        }
        return (node(at: path) ?? filteredFile(at: path)).flatMap(summary(for:))?.isLocked == true
    }

    /// Whether a locked note's text may be on screen, in the editor or a print panel.
    package var showsUnlockedNote: Bool {
        guard !printsLockedNote else {
            return true
        }
        guard !hidesEditor, let session = document?.session else {
            return false
        }
        return session.isProtected && !session.isShut
    }

    /// Whether `path` is a note this account may lock, or remove the lock of: locking one another person shares would
    /// shut them out of it.
    package func canChangeLock(of path: String) -> Bool {
        canPin(path) && !isReceived(path)
    }

    /// File ▸ Lock Note's note, as Pin Note's, but never one behind an iPhone's file list: Remove Lock doesn't name it.
    package var lockCommandPath: String? {
        (selectedPath == nil && hidesEditor ? nil : pinCommandPath).flatMap { canChangeLock(of: $0) ? $0 : nil }
    }

    package func lockTitle(for path: String?) -> String {
        (path.map(isLocked) == true ? MenuCommand.lockNote.alternateTitle : nil) ?? MenuCommand.lockNote.title
    }

    /// Removes the lock of the note at `path`, or asks about locking it: from its sidebar row, for `fromRow`, if that still shows.
    package func changeLock(of path: String, fromRow: Bool = false) async {
        if isLocked(path) {
            await removeLock(of: path)
        } else {
            await askToLock(path, fromRow: fromRow)
        }
    }

    /// Asks whether to lock the note at `path`, saying how many of its images stay readable, once the notes password is
    /// set and unlocked. Naming the open note waits meanwhile, as it would rename the note from under the question.
    func askToLock(_ path: String, fromRow: Bool = false) async {
        guard canChangeLock(of: path) else {
            return
        }
        cancelRename(within: path)
        let selected = selectedPath
        let wasHeld = holdsNaming
        holdsNaming = true
        defer {
            holdsNaming = wasHeld
            if confirmation == nil {
                documentTextChanged()
            }
        }
        guard await unlocksOwnNotes(to: "Unlock your notes to lock another.") else {
            return
        }
        do {
            await saveOpenNotes()
            guard let root else {
                return
            }
            let note = try place(of: path)
            let readableImages = try await services.readableImages(lockingNote: note, in: root)
            // An iPhone's row still counts, but can't ask, while a note slides in over the list.
            let isRowShown = rowsOnScreen[path, default: 0] > 0 && selectedPath == selected
            confirmation = .lockNote(path, readableImages: readableImages, fromRow: fromRow && isRowShown)
        } catch {
            show(WorkspaceError("Couldn't Lock “\((path as NSString).lastPathComponent)”", error))
        }
    }

    /// Locks the note at `path`, which keeps the name it has from now on, its question having told of `readableImages`.
    package func lockNote(_ path: String, readableImages: Int) async {
        let task = Task { await lock(path, readableImages: readableImages) }
        locking = task
        await task.value
    }

    private func lock(_ path: String, readableImages: Int) async {
        autoNameTimer?.cancel()
        // An auto-name under way moves it.
        await transferring?.value
        guard let root else {
            return
        }
        services.workspaceState.setAutoNamed(false, path, in: workspace)
        let name = (path as NSString).lastPathComponent
        do {
            let readable = try await services.notes.lock(place(of: path), in: root)
            if let left = WorkspaceError.imagesStillReadable(readable, told: readableImages, in: name) {
                show(left)
            }
        } catch {
            show(WorkspaceError("Couldn't Lock “\(name)”", error))
        }
    }

    func removeLock(of path: String) async {
        let name = (path as NSString).lastPathComponent
        do {
            let note = try place(of: path)
            guard await unlocks(note, to: "Unlock this note to remove its lock."), let root else {
                return
            }
            let sealed = try await services.notes.removeLock(note, in: root)
            if let locked = WorkspaceError.imagesStillLocked(sealed, in: name) {
                show(locked)
            }
        } catch {
            show(WorkspaceError("Couldn't Remove the Lock on “\(name)”", error))
        }
    }

    /// What asks about locking the note at `path`.
    package func lockQuestion(_ path: String, readableImages: Int) -> String {
        services.lockQuestion(path, readableImages: readableImages, in: workspace)
    }

    // MARK: - Asking for the password

    /// What the open note's gate asks with.
    package func notesUnlock() -> NotesUnlockModel {
        if let unlocking = document?.unlocking {
            return unlocking
        }
        let unlocking = NotesUnlockModel(notes: services.notes) { [weak self] in
            self.flatMap { model in model.openFile.map(model.isReceived) } ?? false
        }
        document?.unlocking = unlocking
        return unlocking
    }

    func notesUnlock(for request: NotesUnlockRequest) -> NotesUnlockModel {
        NotesUnlockModel(notes: services.notes) { [weak self] in
            self.flatMap { model in request.note.flatMap(model.itemPath(of:)).map(model.isReceived) } ?? false
        }
    }

    func newNotesPassword() -> NotesPasswordModel {
        NotesPasswordModel(.set, notes: services.notes)
    }

    func skipUnlocking() {
        notesPrompt.isSkipped = true
        sheet = nil
    }

    /// The window's sheet has closed: what waited on its answer goes on.
    package func sheetClosed() {
        notesPrompt.close()
    }

    /// Whether the account's own key is unlocked and stays so, asking for its password first, or for a first one; `reason`
    /// says why.
    func unlocksOwnNotes(to reason: String) async -> Bool {
        let isOpen = { [services] in services.notes.isUnlocked && !services.noteKeys.isClosing }
        if !isOpen() {
            let request = NotesUnlockRequest(note: nil, reason: reason)
            await show(services.notes.hasPassword ? .unlockNotes(request) : .setNotesPassword, until: isOpen)
        }
        return isOpen()
    }

    /// Whether the note at `note` can be read, asking for its password first; `reason` says why.
    func unlocks(_ note: URL, to reason: String, skip: String? = nil) async -> Bool {
        guard await services.isShut(note) else {
            return true
        }
        await show(.unlockNotes(NotesUnlockRequest(note: note, reason: reason, skip: skip))) { [services] in await !services.isShut(note) }
        if notesPrompt.isSkipped {
            return true
        }
        return await !services.isShut(note)
    }

    /// As `unlocks(_:to:skip:)`, before `item` moves or is copied: locked, a note's images and links can't follow it.
    func unlocksToTransfer(_ item: URL, copying: Bool, isImport: Bool = false) async -> Bool {
        // Its share takes its images along, locked or not (`moveSharedNote`), but not when it's dropped from Finder.
        if !copying, !isImport, services.iCloud.sync?.isSharedNote(item) == true {
            return true
        }
        return await unlocks(
            item,
            to: "Unlock this note so its images and links go with it.",
            skip: copying ? "Copy Without Them" : "Move Without Them"
        )
    }

    /// As `unlocks(_:to:skip:)`, before the note at `path` goes to the Trash: locked, it can't say which images are its
    /// own, and nothing could show those left behind.
    func unlocksToTrash(_ path: String) async -> Bool {
        guard !isReceived(path), let note = try? place(of: path) else {
            return true
        }
        return await unlocks(
            note, to: "Unlock this note so the images only it shows go with it.", skip: "\(PlatformWords.trashAction) Without Them"
        )
    }

    private func isReceived(_ path: String) -> Bool {
        services.iCloud.isReceivedNote(at: path, in: workspace)
    }

    // MARK: - Undo

    /// Refuses `step`, before it changes anything, while a note it reads is locked: a group of steps can't stop partway.
    /// `whileClosing`: the keys about to go wait for it.
    func checkUnlocked(_ step: FileUndoStep, whileClosing: Bool) async throws {
        for note in step.notes where await whileClosing ? services.isShutToStep(note) : services.isShut(note) {
            throw FileUndoError.locked(note)
        }
    }

    /// Puts `step`, which couldn't be done yet, back where it was on the undo manager, by way of `back`, its other way;
    /// `false` once another step went on over it.
    func putBack(_ step: FileUndoStep, over back: FileUndoStep, undoing: Bool) -> Bool {
        guard fileUndoCount == back.registeredAt, let manager = fileUndoManager else {
            return false
        }
        back.retried = step
        if undoing {
            manager.redo()
        } else {
            manager.undo()
        }
        return true
    }

    /// Shows `sheet` until it closes; not over another the window shows, whose answer is still to come. A gate's own check
    /// or another window may unlock what it asks for: it closes once `isOpen`, or its Cancel would go on too.
    private func show(_ sheet: WorkspaceSheet, until isOpen: @escaping () async -> Bool) async {
        notesPrompt.isSkipped = false
        guard isActive, self.sheet == nil else {
            return
        }
        self.sheet = sheet
        let opening = Task { [notes = services.notes, weak self] in
            for await holdsKeys in Observations({ notes.holdsKeys }) where holdsKeys {
                if await isOpen(), !Task.isCancelled {
                    self?.sheet = nil
                    return
                }
            }
        }
        await notesPrompt.closed()
        opening.cancel()
    }
}
