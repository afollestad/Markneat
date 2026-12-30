import Foundation
import MarkneatAppCore
import MarkneatKit

/// What became of an item to move to the Trash, or delete.
enum ItemRemoval {
    /// It stayed: edits that won't save keep the open file, which `closeOpenFile(trashing:)` asks about.
    case kept
    /// `undo` puts it back; `nil` when nothing can, as the Trash didn't say where it went, or it was deleted.
    case removed(undo: FileUndoStep?)
}

/// Moving the sidebar's items to the Trash, or deleting them where there's none.
extension WorkspaceWindowModel {
    /// Whether the file undo under way deletes for good what it would send to the Trash (`FileUndoStep.deletesForGood`).
    @TaskLocal static var deletesForGood = false

    /// What moving `path` to the Trash asks first.
    package func trashQuestion(_ path: String) -> TrashQuestion {
        services.trashQuestion(path, isFolder: isRealFolder(path), in: workspace, words: PlatformWords.trashWords)
    }

    /// What deleting `path` for good asks first.
    func deletionQuestion(_ path: String, withImages: Bool) -> TrashQuestion {
        let takes = isRealFolder(path) ? " Everything in it goes too." : withImages ? " Images only it shows go too." : ""
        return TrashQuestion(
            title: "Delete “\((path as NSString).lastPathComponent)” Immediately?",
            message: "There's no Trash where it's stored.\(takes) You can't undo this.",
            action: "Delete"
        )
    }

    private func isRealFolder(_ path: String) -> Bool {
        node(at: path).map { $0.kind == .folder && !$0.isSymbolicLink } ?? false
    }

    /// What deleting the iCloud workspace `id` does.
    package func deleteWorkspaceMessage(_ id: WorkspaceID) -> String {
        let leaving = services.iCloud.receivedNoteCount(in: id)
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you."
        default: " You'll also leave the \(leaving) notes in it that are shared with you."
        }
        return "Its folder and every file in it move to \(PlatformWords.trash)." + leaves
    }

    /// Moves `path` to the Trash, letting go of the open file first when it's inside, and leaving the notes in it other
    /// people share with this account. Asks to delete it instead when there's no Trash where it is.
    package func moveToTrash(_ path: String) async {
        guard await unlocksToTrash(path) else {
            return
        }
        await remove(path, forGood: false)
    }

    /// Deletes `path` for good, as `moveToTrash(_:)` asked once it couldn't go to the Trash.
    func deleteForGood(_ path: String) async {
        await remove(path, forGood: true)
    }

    private func remove(_ path: String, forGood: Bool) async {
        // The Trash's confirmation asked whether to stop sharing what it holds.
        let answer = trashStopsSharing(path) == nil ? nil : services.iCloud.letTrashStopSharing(at: path, in: workspace)
        var isRemoved = false
        await undoably(forGood ? "Delete" : PlatformWords.trashAction) { [self] in
            do {
                // Edits that won't save keep the open file: discarding them, should the person choose to, goes on to
                // trash it (`removeItem`).
                guard await leaveSharedNotes(at: path),
                      case .removed(let undo) = try await removeItem(path, forGood: forGood, answering: answer) else {
                    return nil
                }
                isRemoved = true
                if let answer {
                    // Here, in the operation, so an Undo queues behind it.
                    await services.iCloud.trashed(answering: answer)
                }
                return undo
            } catch {
                await removalFailed(of: path, error, forGood: forGood)
                return nil
            }
        }
        if let answer, !isRemoved {
            services.iCloud.keepAskingToStopSharing(answer)
        }
    }

    /// Asks to delete `path` instead, when there's no Trash where it is, or says why it didn't go: also when another
    /// question is up, which SwiftUI would go on showing while its answer cleared this one unseen.
    private func removalFailed(of path: String, _ error: any Error, forGood: Bool) async {
        if !forGood, FileOperations.hasNoTrash(error) {
            let withImages = await takesImages(path)
            if confirmation == nil {
                // The answer begins another operation (`serially`).
                confirmation = .deleteForGood(path, withImages: withImages)
                return
            }
        }
        let name = (path as NSString).lastPathComponent
        guard forGood else {
            return show(WorkspaceError(PlatformWords.trashFailure(name), error))
        }
        let title = "Couldn't Delete “\(name)”"
        let partly = isRealFolder(path) ? " Some of what was in it may be gone already." : ""
        show(WorkspaceError(title, message: WorkspaceError(title, error).message + partly))
    }

    /// Whether deleting the item at `path` can take images along: only a note's that can be read, not a link's to one
    /// (`AssetAwareMover.ownImages`).
    private func takesImages(_ path: String) async -> Bool {
        guard node(at: path)?.isSymbolicLink != true, let note = try? place(of: path), MarkdownFileTypes.isMarkdown(note) else {
            return false
        }
        return await !services.isShut(note)
    }

    /// Undoes the step named `name` again, deleting for good what it would send to the Trash, as `stepFailed` asked.
    func undoForGood(_ name: String, registered: Int) {
        // The question held the open note's name, which the undo holds from here.
        cancelConfirmation()
        guard fileUndoCount == registered, let step = fileUndoSteps.allObjects.first(where: { $0.registeredAt == registered }) else {
            show(WorkspaceError("Couldn't Undo \(name)", message: "Something else was done since. Undo that first, then try again."))
            return
        }
        step.deletesForGood = true
        fileUndoManager?.undo()
        // For that run alone: put back, it asks again.
        step.deletesForGood = false
    }

    /// Moves `path` to the Trash, or deletes it `forGood`, letting go of the open file first when it's inside, which opens
    /// again if the item doesn't go. With `expecting`, only that very item; the step that puts it back takes back `answer`.
    private func removeItem(
        _ path: String, expecting identity: FileIdentity? = nil, forGood: Bool = false, answering answer: StopSharingAnswer? = nil
    ) async throws -> ItemRemoval {
        await settleSwitching()
        let url = try place(of: path)
        guard identity?.isSame(as: FileIdentity(of: url)) != false else {
            throw FileUndoError.gone(url)
        }
        let closing = holdsOpenFile(path) ? openFile : nil
        if closing != nil {
            await closeOpenFile(trashing: path)
            guard !holdsOpenFile(path) else {
                return .kept
            }
        }
        let unsaved = await saveOpenNotes(beforeMoving: url)
        let (files, root) = (services.files, root)
        let marks = services.workspaceState.marks(within: path, in: workspace)
        let realPath = FileTreeLister.realPath(of: url)
        var trashed: TrashedItem?
        var images: [String] = []
        do {
            // Finding a note's own images reads the workspace's notes (`FileWork.onQueue`).
            if forGood {
                images = try await FileWork.onQueue { try files.deleteForGood(url, root: root, unsaved: unsaved) }
            } else {
                trashed = try await FileWork.onQueue { try files.moveToTrash(url, root: root, unsaved: unsaved) }
                images = trashed.map { Array($0.companions.keys) } ?? []
            }
        } catch {
            await showAfterFailedRemoval(of: path, reopening: closing)
            throw error
        }
        services.summaries.itemTrashed(at: realPath)
        forgetItem(path)
        await reloadFolders(of: images, beside: path)
        return .removed(undo: trashed.map { trashed in
            FileUndoStep(PlatformWords.trashAction) { model in
                try await model.putBack(trashed, at: path, marks: marks, answer: answer)
            }
        })
    }

    /// Shows `path`, which didn't go, as it is now: a folder may have lost some of its files before one wouldn't go. The
    /// sidebar's selection stays, or a second try would take the note alone rather than its folder.
    private func showAfterFailedRemoval(of path: String, reopening closed: String?) async {
        await reloadFolders(of: [], beside: path)
        for folder in expandedFolders.sorted() where folder == path || folder.hasPrefix(path + "/") {
            await load(folder)
        }
        await reopenIfKept(closed)
    }

    /// Opens `closed` again, if what it closed for left it there. The sidebar's selection stays.
    func reopenIfKept(_ closed: String?) async {
        if let closed, openFile == nil, (try? place(of: closed).checkResourceIsReachable()) == true {
            await open(closed)
        }
    }

    /// Opens `closed` again, once undoing the copy or move that put an item at `landed` failed. Refused, everything stays
    /// where it is, but deleting for good may stop partway.
    func undoFailed(of landed: String?, reopening closed: String?) async {
        if Self.deletesForGood, let landed {
            await showAfterFailedRemoval(of: landed, reopening: closed)
        } else {
            await reopen(closed)
        }
    }

    /// Puts `trashed` back at `path`, with what this Mac remembered of it; the step that moves it to the Trash again.
    private func putBack(_ trashed: TrashedItem, at path: String, marks: ItemMarks, answer: StopSharingAnswer?) async throws -> FileUndoStep {
        let url = try place(of: path)
        let (files, reserved) = (services.files, services.iCloud.sync?.linkedNames(around: url, besides: url))
        let restored = try await FileWork.offMain { try files.putBack(trashed, to: url, reserved: reserved) }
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
            let removal: ItemRemoval
            do {
                removal = try await model.removeItem(path, expecting: identity, answering: again)
            } catch {
                again.map(sharing.keepAskingToStopSharing)
                throw error
            }
            guard case .removed(let undo?) = removal else {
                again.map(sharing.keepAskingToStopSharing)
                throw FileUndoReported()
            }
            if let again {
                await sharing.trashed(answering: again)
            }
            return undo
        }
    }
}
