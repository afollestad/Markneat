import Foundation
import MarkneatKit

/// A folder copying into or out of Markneat, and how far it's got, for the window's progress sheet.
struct FolderTransferProgress: Equatable {
    enum Direction: Equatable {
        case importing
        case exporting
    }

    let direction: Direction
    /// The folder or workspace being copied.
    let name: String
    var fraction: Double = 0
    /// Tells this transfer's progress reports from an earlier one's, which may arrive late.
    let id = UUID()
}

/// Lets a copy's progress through about once per percent, from whatever thread reports it: a report per file would
/// queue thousands of main-actor updates for a large import.
nonisolated final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var reported = -1.0

    /// Whether `fraction` moved far enough since the last one let through (or finishes) to show.
    func admits(_ fraction: Double) -> Bool {
        lock.withLock {
            guard fraction >= 1 || fraction - reported >= 0.01 else {
                return false
            }
            reported = fraction
            return true
        }
    }
}

/// File ▸ Import Folder into iCloud Workspace… and Export Workspace…, which copy a folder's notes into a new iCloud
/// workspace and an iCloud workspace's out to a folder (`FolderCopier`), one at a time per window, with Cancel.
extension WorkspaceWindowModel {
    /// Copies a folder the person picks into a new iCloud workspace named after it, then opens that.
    func importFolder() async {
        // Asked again once the panel closes: an export may have started meanwhile, from the File menu.
        guard folderTransfer == nil, let source = await services.system.chooseFolderToImport(in: hostWindow), folderTransfer == nil else {
            return
        }
        let registry = services.workspaces
        let staged = registry.newImportFolder()
        let name = source.lastPathComponent
        run(FolderTransferProgress(direction: .importing, name: name), from: source, to: staged) { [weak self] in
            guard let self else {
                return
            }
            do {
                let created = try registry.create(named: name, adopting: staged)
                services.router.open(created)
            } catch {
                try? FileManager.default.removeItem(at: staged)
                self.error = WorkspaceError("Couldn't Import “\(name)”", error)
            }
        }
    }

    /// Copies this iCloud workspace, as it's saved now, into a folder named after it wherever the person picks: after
    /// its own folder, whose name the registry made safe, since a workspace's name may hold `/` or start with `.`.
    func exportWorkspace() async {
        guard folderTransfer == nil, internalID != nil, let root else {
            return
        }
        let name = self.name
        guard let parent = await services.system.chooseExportFolder(for: name, in: hostWindow), folderTransfer == nil else {
            return
        }
        await saveOpenFile()
        // A copy of what's on disk would leave out edits that won't save, without a word.
        if let session = document?.session, session.hasUnsavedChanges {
            error = WorkspaceError(
                "Couldn't Export “\(name)”",
                message: "Edits to “\(session.url.lastPathComponent)” couldn't be saved, and the export would leave them out. "
                    + "Save them, then export again."
            )
            return
        }
        let destination = FileNames.unique(stem: root.lastPathComponent, pathExtension: "", in: parent)
        run(FolderTransferProgress(direction: .exporting, name: name), from: root, to: destination) {}
    }

    /// Stops the import or export under way; what it copied so far is removed (`FolderCopier`).
    func cancelFolderTransfer() {
        folderTransferTask?.cancel()
    }

    /// Stops the import or export under way and waits until what it copied is removed, as the window closes or the app
    /// quits: otherwise the process can end with a partial copy left behind.
    func stopFolderTransfer() async {
        guard let task = folderTransferTask else {
            return
        }
        task.cancel()
        await task.value
    }

    /// Copies `source` to `destination`, which mustn't exist yet, showing `progress`; on success runs `finish`.
    private func run(_ progress: FolderTransferProgress, from source: URL, to destination: URL, finish: @escaping @MainActor () -> Void) {
        folderTransfer = progress
        let throttle = ProgressThrottle()
        folderTransferTask = Task { [weak self] in
            do {
                let inventory = try await FolderCopier.inventory(of: source)
                try await FolderCopier.copy(inventory, from: source, into: destination) { fraction in
                    guard throttle.admits(fraction) else {
                        return
                    }
                    Task { @MainActor in
                        if self?.folderTransfer?.id == progress.id {
                            self?.folderTransfer?.fraction = fraction
                        }
                    }
                }
                self?.folderTransfer = nil
                finish()
            } catch {
                self?.folderTransfer = nil
                if !(error is CancellationError) {
                    let verb = progress.direction == .importing ? "Import" : "Export"
                    self?.error = WorkspaceError("Couldn't \(verb) “\(progress.name)”", error)
                }
            }
            self?.folderTransferTask = nil
        }
    }
}
