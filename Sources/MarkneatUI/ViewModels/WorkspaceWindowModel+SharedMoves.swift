import Foundation
import MarkneatAppCore
import MarkneatKit

/// Moves of a note another person shares with this account, which go through its share with its media
/// (`WorkspaceSync.moveSharedNote`), never `AssetAwareMover`.
extension WorkspaceWindowModel {
    /// Moves `path`, a note shared with this account, into `folder`, as `performTransfer` does; the step that undoes it,
    /// or `nil` when it didn't move.
    func moveSharedNote(
        _ path: String,
        to destination: TransferDestination.Place,
        into folder: URL,
        leaving histories: [URL: LinkFollower.WikiHistory],
        landings: DropLandings?
    ) async -> FileUndoStep? {
        guard let root else {
            return nil
        }
        let item = WorkspacePaths.url(of: path, in: root)
        // Refused as `AssetAwareMover.transfer` refuses it; only `moveBack` may make a folder again.
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            let gone = CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: folder, NSFilePathErrorKey: folder.path])
            report(WorkspaceError("Couldn't Move “\(item.lastPathComponent)”", gone))
            return nil
        }
        guard let moved = services.iCloud.sync?.moveSharedNote(at: item, into: folder) else {
            report(WorkspaceError(
                "Couldn't Move “\(item.lastPathComponent)”", message: "It's shared with you, so it stays in the workspaces iCloud syncs."
            ))
            return nil
        }
        let landed = moved.landed
        guard landed.standardizedFileURL != item.standardizedFileURL else {
            return nil
        }
        services.sketchDrafts.itemMoved(from: item, to: landed)
        for (file, destination) in moved.files {
            landings?.record(file, movedTo: destination)
        }
        let crosses = itemPath(of: landed) == nil
        let marks = crosses ? services.workspaceState.marks(within: path, in: workspace) : nil
        await sidebarFollows(path, to: landed, crosses: crosses, copying: false, reopening: nil)
        let found = LinkFollower.histories(histories, movedFrom: item, to: landed)
        let follows = crosses ? SharedFollows(histories: found) : await followLinks(of: moved, from: item, leaving: found)
        services.iCloud.sync?.removeFoldersEmptied(by: moved)
        reportUnrewritten([], linking: follows.unrewritten, to: item.lastPathComponent)
        let leaving = StepHistories(histories: follows.histories, operation: operationsBegun.serial)
        let move = SharedNoteUndo(path: path, item: item, landed: landed, marks: marks, follows: follows.files)
        return FileUndoStep("Move", notes: follows.files.flatMap { $0.followed.map(\.url) }) { model in
            let (found, back) = try await model.moveBack(move, leaving: leaving)
            return model.redoTransferStep(of: back, to: destination, copying: false, leaving: found, landings: landings)
        }
    }

    /// `AppServices.notesToFollowLinksIn`, once what's typed in the windows reaches their notes.
    func notesToFollowLinksIn(from old: URL? = nil, to new: URL? = nil) async -> [URL]? {
        guard let root else {
            return nil
        }
        await saveOpenNotes()
        return await services.notesToFollowLinksIn(root, from: old, to: new)
    }

    func sharedNotesKept(from old: URL? = nil, to new: URL? = nil) -> Set<String> {
        services.sharedNotesKept(from: old, to: new)
    }

    /// `request`, leaving the notes other people share as they are (`sharedNotesKept`); but a copy of one, the person's
    /// own, takes copies of its files along, even where it could reach theirs, which go when the share does.
    func keepingSharedNotes(_ request: AssetAwareMover.Request) -> AssetAwareMover.Request {
        var request = request
        if request.mode == .copy {
            request.copyingOut = Set((services.iCloud.sync?.sharedFiles(of: request.item) ?? []).map { $0.standardizedFileURL.path.lowercased() })
        } else {
            request.keeping = sharedNotesKept()
        }
        request.reserved = services.iCloud.sync?.linkedNames(around: request.folder, besides: request.item)
        return request
    }

    /// Whether `item` is or holds files of a note another person shares with this account that may not go as asked,
    /// saying why: those its note links to where they are, and any going to another workspace, as their copies there
    /// would be the person's, the share's own coming back here.
    func refusesMoving(_ item: URL, copying: Bool, crosses: Bool) -> Bool {
        guard !copying, let note = services.iCloud.sync?.sharedNote(holding: item) else {
            return false
        }
        let holdsNote = note.standardizedFileURL.path.lowercased().hasPrefix(item.standardizedFileURL.path.lowercased() + "/")
        guard !holdsNote || crosses else {
            return false
        }
        let name = note.lastPathComponent
        report(WorkspaceError(
            "Couldn't Move “\(item.lastPathComponent)”",
            message: holdsNote
                ? "“\(name)”, which is shared with you, takes its files with it. Move that note on its own."
                : AppServices.linksInto(item, from: name)
        ))
        return true
    }

    /// Whether renaming the folder at `path` is refused (`AppServices.renameRefusal(ofFolder:root:)`), saying why.
    func refusesRenaming(_ path: String) -> Bool {
        guard let root, let refusal = services.renameRefusal(ofFolder: path, root: root) else {
            return false
        }
        show(refusal)
        return true
    }

    /// Moves the shared note back from where `move` took it, as near where it was as it goes now; where it went.
    private func moveBack(_ move: SharedNoteUndo, leaving carried: StepHistories) async throws -> (StepHistories, String) {
        await settleSwitching()
        let landedPath = itemPath(of: move.landed)
        if let landedPath {
            cancelRename(within: landedPath)
        }
        if let landedPath, !(await settleOpenFile(within: landedPath, leaving: false)) {
            throw FileUndoReported()
        }
        guard let moved = services.iCloud.sync?.moveSharedNote(at: move.landed, into: move.item.deletingLastPathComponent()),
              let backPath = itemPath(of: moved.landed) else {
            throw FileUndoError.gone(move.landed)
        }
        services.sketchDrafts.itemMoved(from: move.landed, to: moved.landed)
        var found = LinkFollower.histories(carried.fresh(at: operationsBegun.serial), movedFrom: move.landed, to: moved.landed)
        if let landedPath {
            await landedHere(landedPath, at: backPath, copying: false)
            if moved.landed.standardizedFileURL == move.item.standardizedFileURL {
                var unrestored: [URL] = []
                for follow in move.follows.reversed() {
                    let linking = await undoFollowed(follow.followed, from: follow.origin, to: follow.landing)
                    if follow.origin == move.item {
                        found.merge(linking.histories) { $1 }
                    }
                    unrestored += linking.unrestored
                }
                reportUnrestored([], linking: Self.once(unrestored), to: move.landed.lastPathComponent)
            } else {
                // Somewhere new, another file having taken its place: the links follow it there instead.
                let follows = await followLinks(of: moved, from: move.landed, leaving: found)
                found = follows.histories
                reportUnrewritten([], linking: follows.unrewritten, to: move.landed.lastPathComponent)
            }
        } else {
            var marks = move.marks ?? .nothing
            let rehome = { (paths: Set<String>) in Set(paths.map { Self.moved($0, from: move.path, to: backPath) }) }
            marks.autoNamed = rehome(marks.autoNamed)
            marks.remoteImages = rehome(marks.remoteImages)
            marks.expanded = rehome(marks.expanded)
            marks.pinned = rehome(marks.pinned)
            await cameBack(backPath, marks: marks)
        }
        services.iCloud.sync?.removeFoldersEmptied(by: moved)
        return (StepHistories(histories: found, operation: operationsBegun.serial), backPath)
    }

    /// Has links elsewhere in the workspace follow the shared note from `note` to where `moved` took it, and each of its
    /// images, which go with it (`followLinks`).
    private func followLinks(
        of moved: SharedNoteMoved,
        from note: URL,
        leaving histories: [URL: LinkFollower.WikiHistory]
    ) async -> SharedFollows {
        guard let root, let notes = await notesToFollowLinksIn() else {
            return SharedFollows(histories: histories)
        }
        let rewrites = services.sessions.rewrites
        let images = moved.files.filter { $0.key.standardizedFileURL != note.standardizedFileURL }.sorted { $0.key.path < $1.key.path }
        let landed = moved.landed
        return await FileWork.onQueue {
            let own = LinkFollower.follow(
                from: note, to: landed, in: notes, carried: true, rewrites: rewrites, root: root, leaving: histories
            )
            var follows = SharedFollows(histories: histories.merging(own.histories) { $1 })
            follows.files = [SharedFollow(origin: note, landing: landed, followed: own.followed)]
            var unrewritten = own.unrewritten
            for (origin, landing) in images {
                // Without the note's wiki histories, which are its alone: an image's follow would settle a note that
                // doesn't name the image, blanking what the note's follow found.
                let outcome = LinkFollower.follow(from: origin, to: landing, in: notes, carried: true, rewrites: rewrites, root: root)
                unrewritten += outcome.unrewritten
                follows.files.append(SharedFollow(origin: origin, landing: landing, followed: outcome.followed))
            }
            follows.unrewritten = Self.once(unrewritten)
            return follows
        }
    }

    /// `notes`, each named once, as a note linking several of the files is reported by each.
    private nonisolated static func once(_ notes: [URL]) -> [URL] {
        var seen: Set<String> = []
        return notes.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}

/// A shared note's move, for its undo: it went from `item`, at `path`, to `landed`.
private struct SharedNoteUndo {
    let path: String
    let item: URL
    let landed: URL
    /// What this Mac remembered of it, when it left the workspace.
    let marks: ItemMarks?
    let follows: [SharedFollow]
}

/// The links that followed a shared note's files.
private struct SharedFollows {
    var files: [SharedFollow] = []
    var histories: [URL: LinkFollower.WikiHistory]
    var unrewritten: [URL] = []
}

/// The links elsewhere in the workspace that followed one of a shared note's files from `origin` to `landing`.
private struct SharedFollow {
    let origin: URL
    let landing: URL
    let followed: [LinkFollower.FollowedNote]
}
