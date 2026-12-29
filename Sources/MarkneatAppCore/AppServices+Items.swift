import Foundation
import MarkneatKit

/// What changing a workspace's items asks, refuses, and carries along, the same on every device.
extension AppServices {
    /// What moving `path` to the trash asks first, calling it `name` (unless given, its file's name, or a note's stem when
    /// leaving it). `isFolder` for a folder itself, not a link to one, which goes alone.
    package func trashQuestion(
        _ path: String, named name: String? = nil, isFolder: Bool, in workspace: WorkspaceRef, words: TrashWords
    ) -> TrashQuestion {
        let fileName = (path as NSString).lastPathComponent
        if iCloud.receivedNote(at: path, in: workspace) != nil {
            return TrashQuestion(
                title: "Leave “\(name ?? (fileName as NSString).deletingPathExtension)”?",
                message: "It moves to \(words.trash) on all your devices, and changes to it stop reaching you. You can't undo this.",
                action: "Leave"
            )
        }
        let leaving = iCloud.receivedNotes(at: path, in: workspace).count
        let leaves = switch leaving {
        case 0: ""
        case 1: " You'll also leave the note in it that's shared with you, which moves to \(words.trash) on all your devices."
        default: " You'll also leave the \(leaving) notes in it that are shared with you, which move to \(words.trash) on all your devices."
        }
        if let stopsSharing = trashStopsSharing(path, in: workspace, words: words) {
            return TrashQuestion(title: stopsSharing.message, message: stopsSharing.detail + leaves, action: "Stop Sharing")
        }
        let message = if isFolder {
            "It and everything in it move to \(words.trash)." + (leaving == 0 ? " \(words.undoThere)" : leaves + " \(words.undoRest)")
        } else {
            words.undo
        }
        return TrashQuestion(title: words.title(name ?? fileName), message: message, action: words.action)
    }

    /// What moving `path` to the trash asks instead of whether to, when it holds notes this person shares: whether to stop
    /// sharing them, which is all sync would ask next.
    package func trashStopsSharing(_ path: String, in workspace: WorkspaceRef, words: TrashWords) -> (message: String, detail: String)? {
        let shared = iCloud.sharedNotes(at: path, in: workspace)
        guard let first = shared.first else {
            return nil
        }
        if shared.count == 1, first.key.lowercased() == path.lowercased() {
            return (ICloudSyncModel.stopSharingMessage(note: path, audience: first.value),
                    "Moving it to \(words.trash) removes it for everyone it's shared with.")
        }
        let removes = shared.count == 1 ? "its shared note for everyone it's" : "its shared notes for everyone they're"
        return (ICloudSyncModel.stopSharingMessage(notes: shared.count, in: (path as NSString).lastPathComponent),
                "It and everything in it move to \(words.trash), which removes \(removes) shared with.")
    }

    /// Leaves the shares of the notes other people share with this account at or below `path` in `workspace`, which go to
    /// the trash; the paths of those it left, for the caller to forget.
    package func leaveSharedNotes(at path: String, in workspace: WorkspaceRef, root: URL) -> [String] {
        iCloud.receivedNotes(at: path, in: workspace).filter { note in
            let realPath = FileTreeLister.realPath(of: WorkspacePaths.url(of: note, in: root))
            guard iCloud.leaveSharedNote(at: note, in: workspace) else {
                return false
            }
            summaries.itemTrashed(at: realPath)
            return true
        }
    }

    /// Why renaming `path` is refused, as a note another person shares that can't change here or one of its files: the
    /// share would refuse it, and the rewrite of the note's links with it.
    package func renameRefusal(ofReceived path: String, in workspace: WorkspaceRef, root: URL) -> WorkspaceError? {
        var note = path
        if iCloud.receivedNote(at: path, in: workspace) == nil {
            let item = WorkspacePaths.url(of: path, in: root)
            // Folders are `renameRefusal(ofFolder:root:)`'s: one holding the whole note moves it only here.
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true,
                  let holder = iCloud.sync?.sharedNote(holding: item).flatMap({ WorkspacePaths.relativePath(of: $0, in: root) }) else {
                return nil
            }
            note = holder
        }
        guard let lock = iCloud.receivedNote(at: note, in: workspace)?.shareLock else {
            return nil
        }
        let owner = note == path ? "" : "It belongs to “\(((note as NSString).lastPathComponent as NSString).deletingPathExtension)”. "
        return WorkspaceError("Can't Rename “\((path as NSString).lastPathComponent)”", message: owner + lock.message())
    }

    /// Why renaming the folder at `path` is refused, as it holds files of a note another person shares with this account
    /// but not the note, which links into it where it is, as no other device would see it renamed.
    package func renameRefusal(ofFolder path: String, root: URL) -> WorkspaceError? {
        let item = WorkspacePaths.url(of: path, in: root)
        guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              let note = iCloud.sync?.sharedNote(holding: item),
              !note.standardizedFileURL.path.lowercased().hasPrefix(item.standardizedFileURL.path.lowercased() + "/") else {
            return nil
        }
        return WorkspaceError("Couldn't Rename “\(item.lastPathComponent)”", message: Self.linksInto(item, from: note.lastPathComponent))
    }

    /// The paths, lowercased, of the notes other people share with this account, whose links stay as written
    /// (`WorkspaceSync.moveSharedNote`): where sync has them, and moved from `old` to `new`, which it may not have heard
    /// of yet. Not one renamed from `old` to `new`, or whose file it is, which renames it for everyone too.
    package func sharedNotesKept(from old: URL? = nil, to new: URL? = nil) -> Set<String> {
        guard let sync = iCloud.sync else {
            return []
        }
        var kept = Set(sync.sharedNoteFiles().map { $0.standardizedFileURL.path.lowercased() })
        guard let old, let new else {
            return kept
        }
        let (source, target) = (old.standardizedFileURL.path.lowercased(), new.standardizedFileURL.path.lowercased())
        for path in kept where path.hasPrefix(source + "/") {
            kept.insert(target + path.dropFirst(source.count))
        }
        let renamed = old.deletingLastPathComponent().standardizedFileURL == new.deletingLastPathComponent().standardizedFileURL
        guard renamed, (try? new.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true else {
            return kept
        }
        let note = sync.sharedNote(holding: new) ?? sync.sharedNote(holding: old) ?? new
        kept.remove(note.standardizedFileURL.path.lowercased())
        return kept
    }

    /// The notes in `root`, saved first, for links in them to follow an item from `old` to `new`: `LinkFollower` rewrites
    /// what's on disk. Never one another person shares (`sharedNotesKept`).
    package func notesToFollowLinksIn(_ root: URL, from old: URL? = nil, to new: URL? = nil) async -> [URL] {
        await sessions.flush(within: root)
        let kept = sharedNotesKept(from: old, to: new)
        // Walked afresh, not a window's list (`fileIndex`), which lags the disk by a moment: a note written just before
        // would be missed.
        return await WorkspaceFileIndex.crawl(root).files.map { WorkspacePaths.url(of: $0, in: root) }
            .filter { !kept.contains($0.standardizedFileURL.path.lowercased()) }
    }

    /// Points the links of `notes` that led to `old` at `new`, once it moved or was renamed there (`LinkFollower`).
    package func followLinks(
        from old: URL,
        to new: URL,
        in notes: [URL],
        root: URL,
        carried: Bool,
        leaving histories: [URL: LinkFollower.WikiHistory] = [:],
        progress: CopyProgress? = nil
    ) async -> LinkFollower.Outcome {
        let rewrites = sessions.rewrites
        return await FileWork.onQueue {
            LinkFollower.follow(
                from: old, to: new, in: notes, carried: carried, rewrites: rewrites, root: root, leaving: histories, progress: progress
            )
        }
    }

    package static func linksInto(_ item: URL, from note: String) -> String {
        let isFolder = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        return "“\(note)”, which is shared with you, links \(isFolder ? "into" : "to") it where it is."
    }
}

/// What moving an item to the trash, or deleting it for good, asks first.
package struct TrashQuestion: Equatable {
    package let title: String
    package let message: String
    package let action: String

    package init(title: String, message: String, action: String) {
        self.title = title
        self.message = message
        self.action = action
    }
}

/// How a device names its trash, and the way back from it.
package struct TrashWords: Sendable {
    package static let trash = TrashWords(trash: "the Trash", action: "Move to Trash", titleVerb: "Move", titleEnd: " to the Trash")
    package static let recentlyDeleted = TrashWords(trash: "Recently Deleted", action: "Delete", titleVerb: "Delete", titleEnd: "")
    /// The watch has no undo.
    package static let watch = TrashWords(
        trash: "Recently Deleted", action: "Delete", titleVerb: "Delete", titleEnd: "",
        undo: "You can restore it from Recently Deleted.", undoThere: "You can restore it from there.",
        undoRest: "You can restore the rest from there."
    )

    /// Where a deletion goes, mid-sentence.
    package let trash: String
    package let action: String
    private let titleVerb: String
    private let titleEnd: String
    package var undo = "You can undo this."
    /// `undo`, after a sentence naming `trash`.
    package var undoThere = "You can undo this."
    /// `undoThere`, after a sentence on what deleting leaves for good.
    package var undoRest = "You can undo this for the rest."

    package func title(_ name: String) -> String {
        "\(titleVerb) “\(name)”\(titleEnd)?"
    }

    package func failure(_ name: String) -> String {
        "Couldn't \(titleVerb) “\(name)”\(titleEnd)"
    }
}
