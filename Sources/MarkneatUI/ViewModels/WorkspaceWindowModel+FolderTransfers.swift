import Foundation
import MarkneatAppCore
import MarkneatKit

/// A folder copying into or out of Markneat, or a sidebar item moving or copying, and how far it's got, for the
/// window's progress sheet.
package struct FolderTransferProgress: Equatable {
    package enum Direction: Equatable {
        case importing
        case exporting
        /// A sidebar item moving or copying (`ItemTransfer`).
        case moving
        case copying
    }

    package let direction: Direction
    /// The folder, workspace, or item being copied or moved.
    package let name: String
    package var fraction: Double = 0
    /// Whether Cancel still stops it: a move or copy no longer can once its item has gone (`CopyProgress.commit()`).
    package var isCancellable = true
    /// Whether the links of the workspace's other notes are following the item that moved (`followLinks`).
    package var isFollowingLinks = false
    /// Tells this transfer's progress reports from an earlier one's, which may arrive late.
    let id = UUID()
}

/// A sidebar move or copy under way (`performTransfer`), which the window's progress sheet shows once it's taken
/// `printProgressDelay`: what the sheet shows of it, kept as it goes, and the progress of its stage under way, the
/// transfer's own and then its links following.
@MainActor
final class ItemTransfer {
    var shown: FolderTransferProgress
    fileprivate(set) var progress = CopyProgress()
    fileprivate var throttle = ProgressThrottle()
    fileprivate var showing: Task<Void, Never>?

    fileprivate init(_ shown: FolderTransferProgress) {
        self.shown = shown
    }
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
    package func importFolder() async {
        // Asked again once the panel closes: an export may have started meanwhile, from the File menu.
        guard folderTransfer == nil, let source = await editor.system.chooseFolderToImport(in: hostWindow), folderTransfer == nil else {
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

    /// Copies this iCloud workspace, as it's saved now, out to a folder wherever the person picks, named after its own
    /// folder, whose name the registry made safe, since a workspace's name may hold `/` or start with `.`.
    package func exportWorkspace() async {
        guard folderTransfer == nil, internalID != nil, let root else {
            return
        }
        let name = self.name
        await editor.system.exportFolder(of: name, in: hostWindow) { parent in
            // Asked again once the panel closes: an import may have started meanwhile, from the File menu.
            guard folderTransfer == nil else {
                return false
            }
            await saveOpenFile()
            // A copy of what's on disk would leave out edits that won't save, without a word.
            if let session = document?.session, session.hasUnsavedChanges {
                error = WorkspaceError(
                    "Couldn't Export “\(name)”",
                    message: "Edits to “\(session.url.lastPathComponent)” couldn't be saved, and the export would leave them out. "
                        + "Save them, then export again."
                )
                return false
            }
            let destination = FileNames.unique(stem: root.lastPathComponent, pathExtension: "", in: parent)
            return await run(FolderTransferProgress(direction: .exporting, name: name), from: root, to: destination) {}.value
        }
    }

    /// Stops the import, export, or sidebar move or copy the sheet shows; what it copied so far is removed
    /// (`FolderCopier`, `AssetAwareMover`), unless a move or copy has gone too far to stop.
    package func cancelFolderTransfer() {
        if let itemTransfer, folderTransfer?.id == itemTransfer.shown.id {
            itemTransfer.progress.cancel()
            // Pressed once, as it takes back what it copied.
            itemTransfer.shown.isCancellable = false
            showProgress(of: itemTransfer)
        } else {
            folderTransferTask?.cancel()
        }
    }

    // MARK: - Sidebar moves and copies

    /// Starts counting a sidebar move or copy of `name`, shown once it has taken `printProgressDelay` while the window
    /// shows no other progress (an import, a print, images coming in), as it shows one sheet at a time; its progress
    /// (`ItemTransfer.progress`) goes to the transfer, which Cancel stops.
    func beginItemTransfer(of name: String, copying: Bool) -> ItemTransfer {
        let transfer = ItemTransfer(FolderTransferProgress(direction: copying ? .copying : .moving, name: name))
        transfer.progress = stageProgress(of: transfer)
        itemTransfer = transfer
        let clock = services.clock
        transfer.showing = Task { [weak self, weak transfer] in
            guard (try? await clock.sleep(for: Self.printProgressDelay)) != nil, let self, let transfer, itemTransfer === transfer,
                  folderTransfer == nil, imageImport == nil, exportProgress == nil else {
                return
            }
            folderTransfer = transfer.shown
        }
        return transfer
    }

    /// Moves `transfer` on to its links following the item, which it can't stop: the item has gone. Returns the
    /// progress their follow counts on (`LinkFollower.follow(…progress:)`).
    func followingLinks(of transfer: ItemTransfer) -> CopyProgress {
        transfer.progress = stageProgress(of: transfer)
        transfer.throttle = ProgressThrottle()
        transfer.shown.fraction = 0
        transfer.shown.isCancellable = false
        transfer.shown.isFollowingLinks = true
        showProgress(of: transfer)
        return transfer.progress
    }

    /// Ends `transfer`, shown or not yet.
    func endItemTransfer(_ transfer: ItemTransfer) {
        transfer.showing?.cancel()
        if itemTransfer === transfer {
            itemTransfer = nil
        }
        if folderTransfer?.id == transfer.shown.id {
            folderTransfer = nil
        }
    }

    /// A progress for `transfer`'s next stage, whose reports, from whatever thread counts it, it takes on the main actor.
    private func stageProgress(of transfer: ItemTransfer) -> CopyProgress {
        CopyProgress { [weak self, weak transfer] in
            Task { @MainActor in
                guard let self, let transfer else {
                    return
                }
                let (done, total) = transfer.progress.takeReport()
                let fraction = total > 0 ? min(Double(done) / Double(total), 1) : 0
                let isCancellable = !transfer.shown.isFollowingLinks && !transfer.progress.isCommitted && !transfer.progress.isCancelled
                guard transfer.throttle.admits(fraction) || isCancellable != transfer.shown.isCancellable else {
                    return
                }
                transfer.shown.fraction = fraction
                transfer.shown.isCancellable = isCancellable
                self.showProgress(of: transfer)
            }
        }
    }

    /// Shows how far `transfer` has got, where the sheet shows it.
    private func showProgress(of transfer: ItemTransfer) {
        if folderTransfer?.id == transfer.shown.id {
            folderTransfer = transfer.shown
        }
    }

    /// Stops the import or export under way and waits until what it copied is removed, as the window closes or the app
    /// quits: otherwise the process can end with a partial copy left behind.
    func stopFolderTransfer() async {
        guard let task = folderTransferTask else {
            return
        }
        task.cancel()
        _ = await task.value
    }

    /// Copies `source` to `destination`, which mustn't exist yet, showing `progress`; on success runs `finish`. The task
    /// tells whether the copy finished.
    @discardableResult
    private func run(
        _ progress: FolderTransferProgress,
        from source: URL,
        to destination: URL,
        finish: @escaping @MainActor () -> Void
    ) -> Task<Bool, Never> {
        folderTransfer = progress
        let throttle = ProgressThrottle()
        let task = Task { [weak self] in
            let scoped = source.startAccessingSecurityScopedResource()
            defer {
                if scoped {
                    source.stopAccessingSecurityScopedResource()
                }
            }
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
                self?.folderTransferTask = nil
                finish()
                return true
            } catch {
                self?.folderTransfer = nil
                if !(error is CancellationError) {
                    let verb = progress.direction == .importing ? "Import" : "Export"
                    self?.error = WorkspaceError("Couldn't \(verb) “\(progress.name)”", error)
                }
                self?.folderTransferTask = nil
                return false
            }
        }
        folderTransferTask = task
        return task
    }
}
