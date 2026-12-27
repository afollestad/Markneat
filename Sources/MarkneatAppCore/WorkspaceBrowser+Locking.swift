import Foundation
import MarkneatKit

/// Locking notes from the watch by the rules the other apps' windows do (`AppServices+Locking.swift`).
extension WorkspaceBrowser {
    /// Not one another person shares: locked, it would shut them out of it.
    package func canChangeLock(of path: String) -> Bool {
        MarkdownFileTypes.isMarkdown(URL(fileURLWithPath: path)) && !isReceived(path)
    }

    /// What asks about locking the note at `path`, once the open notes are saved. Throws while its images can't be told.
    package func lockQuestion(_ path: String) async throws -> LockQuestion {
        let root = try foundRoot()
        await services.sessions.flush(within: root)
        let images = try await services.readableImages(lockingNote: WorkspacePaths.url(of: path, in: root), in: root)
        return LockQuestion(detail: services.lockQuestion(path, readableImages: images, in: workspace), readableImages: images)
    }

    /// Locks the note at `path`, once the notes are unlocked, its question having told of `readableImages`.
    package func lock(_ path: String, readableImages: Int) async -> FileOutcome {
        let name = (path as NSString).lastPathComponent
        do {
            let root = try foundRoot()
            let readable = try await services.notes.lock(WorkspacePaths.url(of: path, in: root), in: root)
            return .done(path, warning: .imagesStillReadable(readable, told: readableImages, in: name))
        } catch {
            return .failed(WorkspaceError("Couldn't Lock “\(name)”", error))
        }
    }

    /// Makes the note at `path` plain again, once it's unlocked (`isShut(_:)`).
    package func removeLock(_ path: String) async -> FileOutcome {
        let name = (path as NSString).lastPathComponent
        do {
            let root = try foundRoot()
            let sealed = try await services.notes.removeLock(WorkspacePaths.url(of: path, in: root), in: root)
            return .done(path, warning: .imagesStillLocked(sealed, in: name))
        } catch {
            return .failed(WorkspaceError("Couldn't Remove the Lock on “\(name)”", error))
        }
    }

    /// Whether the note at `path` is locked with a key that isn't unlocked.
    package func isShut(_ path: String) async -> Bool {
        guard let url = url(of: path) else {
            return false
        }
        return await services.isShut(url)
    }

    /// Whether deleting the note at `path` would leave the images only it shows behind, which it can't tell while it's
    /// shut.
    package func leavesImages(trashing path: String) async -> Bool {
        guard !isReceived(path) else {
            return false
        }
        return await isShut(path)
    }

    package func url(of path: String) -> URL? {
        root.map { WorkspacePaths.url(of: path, in: $0) }
    }

    /// What asks for the password of the note at `path`, wherever it moves.
    package func notesUnlock(for path: @autoclosure @escaping () -> String) -> NotesUnlockModel {
        NotesUnlockModel(notes: services.notes) { [weak self] in self?.isReceived(path()) ?? false }
    }

    private func isReceived(_ path: String) -> Bool {
        services.iCloud.isReceivedNote(at: path, in: workspace)
    }

    private func foundRoot() throws -> URL {
        guard let root else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: Self.unreadable])
        }
        return root
    }
}
