import Foundation
import MarkneatAppCore
import MarkneatKit
import Observation

/// A sidebar row's mark for a shared note.
package enum SharedMark: Equatable {
    /// This person shares it.
    case sharing(ShareAudience)
    /// Another person shares it with this account.
    case received(ReceivedNote)

    /// Its tooltip and spoken name.
    package var label: String {
        switch self {
        case .sharing(let audience):
            audience.description.map { "Shared with \($0)" } ?? "Shared"
        case .received(let note):
            NoteShareStatus.receivedSummary(ownerName: note.ownerName, isReadOnly: note.isReadOnly, isDetached: note.isDetached)
        }
    }
}

/// Notes other people share with this account: their marks, their lock, and leaving them.
extension WorkspaceWindowModel {
    static let leaveSharedNoteTitle = "Leave Shared Note…"

    /// The note at `path` another person shares with this account.
    func receivedNote(at path: String) -> ReceivedNote? {
        services.iCloud.receivedNote(at: path, in: workspace)
    }

    /// The mark on the note at `node` in the sidebar, when it's shared either way.
    package func sharedMark(for node: FileTreeNode) -> SharedMark? {
        if let note = receivedNote(at: node.relativePath) {
            return .received(note)
        }
        return sharedAudience(for: node).map(SharedMark.sharing)
    }

    /// The open note's share, when it's shared either way.
    package func openNoteShareStatus() -> NoteShareStatus? {
        openFile.flatMap { services.iCloud.shareStatus(ofNoteAt: $0, in: workspace) }
    }

    /// Move to Trash's title for `path`: leaving it, for a note another person shares.
    package func trashTitle(for path: String?) -> String {
        path.flatMap(receivedNote(at:)) == nil ? MenuCommand.moveToTrash.title : Self.leaveSharedNoteTitle
    }

    static func shareLock(of note: ReceivedNote) -> ShareLock? {
        if note.isDetached {
            return .detached
        }
        return note.isReadOnly ? .viewOnly(owner: note.ownerName) : nil
    }

    /// Why `lock` keeps a note from changing, as a sentence, or its rest (`startingSentence` false).
    package static func message(for lock: ShareLock, startingSentence: Bool = true) -> String {
        switch lock {
        case .viewOnly(let owner):
            "\(owner ?? (startingSentence ? "Its owner" : "its owner")) shares this note with you to view only."
        case .detached:
            "iCloud no longer lists this note as shared with you, so changes to it wouldn't reach anyone."
        }
    }

    /// Locks `document`'s session as the share of its note allows, following the share and the note's renames, for as
    /// long as it's the one open.
    func followShareLock(of document: OpenDocument) {
        guard let session = document.session else {
            return
        }
        Task { [weak self, weak document, session] in
            let locks = Observations { [weak self, weak document] () -> (isOpen: Bool, lock: ShareLock?) in
                guard let self, let document, self.document === document else {
                    return (false, nil)
                }
                return (true, openFile.flatMap(receivedNote(at:)).flatMap(Self.shareLock(of:)))
            }
            for await (isOpen, lock) in locks {
                guard isOpen else {
                    return
                }
                session.lock(lock)
            }
        }
    }

    /// Whether renaming `path` is refused, as a note another person shares that can't change here or one of its files,
    /// telling the person why: the share would refuse it, and the rewrite of the note's links with it.
    func refusesRenamingReceived(_ path: String) -> Bool {
        guard let root else {
            return false
        }
        var note = path
        if receivedNote(at: path) == nil {
            let item = WorkspacePaths.url(of: path, in: root)
            // Folders are `refusesRenaming`'s: one holding the whole note moves it only here.
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true,
                  let holder = services.iCloud.sync?.sharedNote(holding: item).flatMap({ WorkspacePaths.relativePath(of: $0, in: root) }) else {
                return false
            }
            note = holder
        }
        guard let lock = receivedNote(at: note).flatMap(Self.shareLock(of:)) else {
            return false
        }
        let owner = note == path ? "" : "It belongs to “\(((note as NSString).lastPathComponent as NSString).deletingPathExtension)”. "
        error = WorkspaceError("Can't Rename “\((path as NSString).lastPathComponent)”", message: owner + Self.message(for: lock))
        return true
    }

    /// Leaves the shares of the notes other people share with this account at or below `path`, letting go of the open
    /// file first when it's inside; whether `path` is still there to move to the Trash. Edits that won't save keep the
    /// open file, as in `trashItem`.
    func leaveSharedNotes(at path: String) async -> Bool {
        let notes = services.iCloud.receivedNotes(at: path, in: workspace)
        guard !notes.isEmpty, let root else {
            return true
        }
        await settleSwitching()
        if holdsOpenFile(path) {
            await closeOpenFile(trashing: path)
            guard !holdsOpenFile(path) else {
                return false
            }
        }
        for note in notes {
            let realPath = FileTreeLister.realPath(of: WorkspacePaths.url(of: note, in: root))
            if services.iCloud.leaveSharedNote(at: note, in: workspace) {
                services.summaries.itemTrashed(at: realPath)
                forgetItem(note)
            }
        }
        // Leaving takes the folders it empties too.
        var folder = WorkspacePaths.parent(of: notes[0])
        while !folder.isEmpty, !FileManager.default.fileExists(atPath: WorkspacePaths.url(of: folder, in: root).path) {
            folder = WorkspacePaths.parent(of: folder)
        }
        await load(folder)
        return FileManager.default.fileExists(atPath: WorkspacePaths.url(of: path, in: root).path)
    }
}
