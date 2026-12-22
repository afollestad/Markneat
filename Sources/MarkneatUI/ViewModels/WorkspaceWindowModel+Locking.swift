import Foundation
import MarkneatAppCore
import MarkneatKit

/// Locking notes with the account's password and unlocking them (`NotesLockService`), and asking for the password before
/// what needs it.
extension WorkspaceWindowModel {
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

    /// Removes the lock of the note at `path`, or asks about locking it.
    package func changeLock(of path: String) async {
        if isLocked(path) {
            await removeLock(of: path)
        } else {
            await askToLock(path)
        }
    }

    /// Asks whether to lock the note at `path`, saying how many of its images stay readable, once the notes password is
    /// set and unlocked. Naming the open note waits meanwhile, as it would rename the note from under the question.
    func askToLock(_ path: String) async {
        guard canChangeLock(of: path) else {
            return
        }
        cancelRename(within: path)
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
            let unsaved = services.sessions.sessionsWithUnsavedChanges.map(\.url)
            let keys = NoteKeyring(services.noteKeys.all)
            let images = try await FileWork.onQueue {
                try AssetAwareMover.lockableImages(of: note, in: root, unsaved: unsaved, keys: keys)
            }
            confirmation = .lockNote(path, readableImages: images.readable.count)
        } catch {
            self.error = WorkspaceError("Couldn't Lock “\((path as NSString).lastPathComponent)”", error)
        }
    }

    /// Locks the note at `path`, which keeps the name it has from now on.
    package func lockNote(_ path: String) async {
        autoNameTimer?.cancel()
        // An auto-name under way moves it.
        await transferring?.value
        guard let root else {
            return
        }
        services.workspaceState.setAutoNamed(false, path, in: workspace)
        do {
            try await services.notes.lock(place(of: path), in: root)
        } catch {
            self.error = WorkspaceError("Couldn't Lock “\((path as NSString).lastPathComponent)”", error)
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
            if !sealed.isEmpty {
                error = WorkspaceError("Some Images Are Still Locked", message: "“\(name)” isn't locked anymore, but "
                    + "\(WorkspaceError.names(sealed)) couldn't be opened, and won't show in other apps.")
            }
        } catch {
            self.error = WorkspaceError("Couldn't Remove the Lock on “\(name)”", error)
        }
    }

    /// What asks about locking the note at `path`.
    package func lockQuestion(_ path: String, readableImages: Int) -> String {
        var locks = "Only your notes password will open it, here and on your other devices."
        if services.iCloud.sharedAudience(of: path, in: workspace) != nil {
            locks += " People you share it with will need that password too, which opens all your locked notes."
        }
        return switch readableImages {
        case 0: locks + " The images only it shows are locked too."
        case 1: locks + " One of its images stays readable: another note shows or links to it, or it's outside this workspace."
        default: locks + " \(readableImages) of its images stay readable: other notes show or link to them, or they're outside "
            + "this workspace."
        }
    }

    // MARK: - Asking for the password

    /// What the open note's gate asks with.
    package func notesUnlock() -> NotesUnlockModel {
        NotesUnlockModel(notes: services.notes) { [weak self] in
            self.flatMap { model in model.openFile.map(model.isReceived) } ?? false
        }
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

    /// Whether the account's own key is unlocked, asking for its password first, or for a first one; `reason` says why.
    func unlocksOwnNotes(to reason: String) async -> Bool {
        if !services.notes.hasPassword {
            await show(.setNotesPassword)
        } else if !services.notes.isUnlocked {
            await show(.unlockNotes(NotesUnlockRequest(note: nil, reason: reason)))
        }
        return services.notes.isUnlocked
    }

    /// Whether the note at `note` can be read, asking for its password first; `reason` says why.
    func unlocks(_ note: URL, to reason: String, skip: String? = nil) async -> Bool {
        guard await isShut(note) else {
            return true
        }
        await show(.unlockNotes(NotesUnlockRequest(note: note, reason: reason, skip: skip)))
        if notesPrompt.isSkipped {
            return true
        }
        return await !isShut(note)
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

    private func isShut(_ note: URL) async -> Bool {
        guard MarkdownFileTypes.isMarkdown(note) else {
            return false
        }
        let keys = services.noteKeys
        return await FileWork.onQueue { MarkdownFileStore.isLocked(note, to: keys) }
    }

    private func isReceived(_ path: String) -> Bool {
        services.iCloud.isReceivedNote(at: path, in: workspace)
    }

    // MARK: - Undo

    /// Refuses `step`, before it changes anything, while a note it reads is locked: a group of steps can't stop partway.
    func checkUnlocked(_ step: FileUndoStep) async throws {
        for note in step.notes where await isShut(note) {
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

    /// Shows `sheet` until it closes; not over another the window shows, whose answer is still to come.
    private func show(_ sheet: WorkspaceSheet) async {
        notesPrompt.isSkipped = false
        guard isActive, self.sheet == nil else {
            return
        }
        self.sheet = sheet
        await notesPrompt.closed()
    }
}
