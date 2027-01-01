import Foundation
import MarkneatKit

/// Locking notes and removing their locks, and what an unlock finishes for those locked before.
extension NotesLockService {
    package enum LockingError: LocalizedError, Equatable {
        /// The account's password isn't set, or isn't unlocked.
        case needsPassword
        /// The note's open edits couldn't be saved, or wait on a conflict.
        case unsavedEdits
        /// The device's check opened only what an earlier password locked (`resetPassword`).
        case earlierKeys

        package var errorDescription: String? {
            switch self {
            case .needsPassword: "Your notes locked again. Unlock them, then try again."
            case .unsavedEdits: "Its changes couldn't be saved. Try again once they are."
            case .earlierKeys: "This device can't open your locked notes: the password was changed on another one. Press Set "
                + "Password again to go on without them."
            }
        }
    }

    /// A workspace's folder, with the access that reaches it.
    struct WorkspaceFolder: Sendable {
        let workspace: WorkspaceRef
        let root: URL
        let access: FolderAccess?
    }

    /// Locks the note at `note`, in the workspace whose folder is `root`, with the images only locked notes show; those
    /// that stay readable. Open, it stays open until the next relock.
    @discardableResult
    package func lock(_ note: URL, in root: URL) async throws -> [URL] {
        try await serially { [self] in
            guard let key else {
                throw LockingError.needsPassword
            }
            try await settle(note)
            let (own, unsaved) = (NoteKeyring(keys.all), unsaved)
            let readable = try await FileWork.onQueue {
                try MarkdownFileStore.lock(note, with: key)
                ImageReads.keepPrivate(try AssetAwareMover.remoteImages(of: note, keys: own))
                return try AssetAwareMover.sealImages(of: note, in: root, unsaved: unsaved, keys: own)
            }
            await services.sessions.session(for: note)?.checkDisk()
            services.summaries.noteLocked(at: FileTreeLister.realPath(of: note))
            services.windows.models.forEach { $0.notesLocked(at: [note]) }
            keysChanged()
            noteActivity()
            await services.iCloud.sync?.notesLocked([note], keys: own)
            return readable
        }
    }

    /// Makes the note at `note` plain again, with the images it shows; those that couldn't be. Throws
    /// `MarkdownFileError.locked` while its key isn't unlocked.
    @discardableResult
    package func removeLock(_ note: URL, in root: URL) async throws -> [URL] {
        try await serially { [self] in
            try await settle(note)
            let own = NoteKeyring(keys.all)
            let sealed = try await FileWork.onQueue {
                try MarkdownFileStore.removeLock(note, keys: own)
                return try AssetAwareMover.openImages(of: note, in: root, keys: own)
            }
            await services.sessions.session(for: note)?.checkDisk()
            services.summaries.lockRemoved(at: FileTreeLister.realPath(of: note))
            keysChanged()
            return sealed
        }
    }

    /// Lands and saves the edits of the note at `note`, if it's open.
    private func settle(_ note: URL) async throws {
        guard let session = services.sessions.session(for: note) else {
            return
        }
        if let owner = services.sessions.owner(of: session) {
            await services.windows.model(owning: owner)?.finishForBackground()
        }
        await session.flush()
        guard !session.hasUnsavedChanges else {
            throw LockingError.unsavedEdits
        }
    }

    /// Seals the images added to the open notes since they were, which only their keys can.
    func sealImagesOfOpenNotes() async {
        let folders = workspaceFolders()
        let notes = services.sessions.sessions.filter { $0.key != nil }.compactMap { session in
            folders.first { isOwned(session.url, in: $0) }.map { (session.url, $0.root) }
        }
        await sealImages(of: notes)
        withExtendedLifetime(folders) {}
    }

    /// What another device's lock, a crash, or a change cut short left undone, now that the keys are here.
    func catchUp() {
        let previous = catchingUp
        catchingUp = Task { [self, services] in
            await previous?.value
            guard !keys.isEmpty else {
                return
            }
            let own = NoteKeyring(keys.all)
            await finishResealing()
            var notes: [(note: URL, root: URL)] = []
            let folders = workspaceFolders()
            for folder in folders {
                let found = await FileWork.onQueue { Self.lockedNotes(in: folder.root, keys: own) }
                if !found.isEmpty {
                    await services.forgetText(ofLocked: found, in: folder.workspace, root: folder.root)
                }
                notes += found.filter { isOwned($0, in: folder) }.map { ($0, folder.root) }
            }
            await sealImages(of: notes, keys: own)
            withExtendedLifetime(folders) {}
            let files = filesAlone
            await FileWork.onQueue { Self.keepWebImagesPrivate(of: files.map(\.file).filter { MarkdownFileStore.isLocked($0) }, keys: own) }
            withExtendedLifetime(files) {}
            await services.iCloud.sync?.notesLocked(notes.map(\.note), keys: own)
            services.iCloud.sync?.notesUnlocked()
            // Apart, or a server out of reach would hold the next one.
            forgettingRecents = forgettingRecents ?? Task {
                await forgetTextInRecents(keys: own)
                withExtendedLifetime(services) {}
            }
        }
    }

    /// Forgets the text of the locked notes in folders opened lately that no window shows. Their images stay as they are:
    /// a folder around one may hold a plain note that shows them.
    private func forgetTextInRecents(keys own: NoteKeyring) async {
        defer { forgettingRecents = nil }
        for location in services.recents.folders where services.windows.models(for: .folder(location)).isEmpty {
            let found = await FileWork.onQueue { () -> (folder: WorkspaceFolder, notes: [URL])? in
                location.open(mounting: false).map { opened in
                    let folder = WorkspaceFolder(workspace: .folder(location), root: opened.location.url, access: opened.access)
                    return (folder, Self.lockedNotes(in: folder.root, keys: own))
                }
            }
            if let (folder, notes) = found, !notes.isEmpty {
                await services.forgetText(ofLocked: notes, in: folder.workspace, root: folder.root)
                withExtendedLifetime(folder) {}
            }
        }
    }

    /// The locked notes in `root`, the web images they show, cached here before another device locked them, kept private.
    private nonisolated static func lockedNotes(in root: URL, keys: NoteKeyring) -> [URL] {
        let found = LockedFiles.notes(in: root)
        keepWebImagesPrivate(of: found, keys: keys)
        return found
    }

    private nonisolated static func keepWebImagesPrivate(of notes: [URL], keys: NoteKeyring) {
        ImageReads.keepPrivate(notes.flatMap { (try? AssetAwareMover.remoteImages(of: $0, keys: keys)) ?? [] })
    }

    private func sealImages(of notes: [(note: URL, root: URL)], keys own: NoteKeyring? = nil) async {
        guard !notes.isEmpty else {
            return
        }
        let (own, unsaved) = (own ?? NoteKeyring(keys.all), unsaved)
        await FileWork.onQueue {
            for (note, root) in notes {
                _ = try? AssetAwareMover.sealImages(of: note, in: root, unsaved: unsaved, keys: own)
            }
        }
    }

    /// Not one another person shares: only its owner can see which of its images their other notes show.
    private func isOwned(_ note: URL, in folder: WorkspaceFolder) -> Bool {
        guard let path = WorkspacePaths.relativePath(of: note, in: folder.root) else {
            return false
        }
        return !services.iCloud.isReceivedNote(at: path, in: folder.workspace)
    }

    private var unsaved: [URL] {
        services.sessions.sessionsWithUnsavedChanges.map(\.url)
    }

    /// The iCloud workspaces' folders and those windows show, and, when asked, the ones opened lately; none on a
    /// server that isn't mounted, which waiting for would hold the main actor.
    func workspaceFolders(includingRecents: Bool = false) -> [WorkspaceFolder] {
        var workspaces = services.workspaces.workspaces.map { WorkspaceRef.internal($0.id) }
        for shown in services.windows.models.map(\.workspace) where !workspaces.contains(shown) {
            // Nothing around a file opened alone can be read (`filesAlone`).
            if case .file = shown {
                continue
            }
            workspaces.append(shown)
        }
        if includingRecents {
            workspaces += services.recents.folders.map(WorkspaceRef.folder).filter { !workspaces.contains($0) }
        }
        return workspaces.compactMap { workspace in
            services.open(workspace, mounting: false).map { WorkspaceFolder(workspace: workspace, root: $0.url, access: $0.access) }
        }
    }

    /// The files windows show alone (`WorkspaceRef.file`), each with its access held.
    var filesAlone: [(file: URL, access: FolderAccess)] {
        services.windows.models.compactMap { model in
            guard case .file(let location) = model.workspace, let found = services.openAlone(location, mounting: false) else {
                return nil
            }
            return (URL(fileURLWithPath: found.location.path, isDirectory: false), found.access)
        }
    }
}
