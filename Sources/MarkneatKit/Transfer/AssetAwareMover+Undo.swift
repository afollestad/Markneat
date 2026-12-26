import CryptoKit
import Foundation

/// Undoing a transfer: a move's item goes back, its rewritten notes as they were, the images it took along back where
/// they were, and its image copies to the Trash; a copy goes to the Trash. Only while everything is as the transfer
/// left it (`FileUndoError`): undoing never writes over a change.
extension AssetAwareMover {
    /// A note a transfer landed, as it left it: undoing checks it's unchanged, then puts its references back if it rewrote
    /// them.
    public struct LandedNote: Sendable, Equatable {
        public let url: URL
        let digest: Data
        let reversal: MarkdownReferences.Reversal
        /// The wiki links' targets the reversal puts back, by name (`MarkdownReferences.Rewrite.wikiTargets`).
        let wikiTargets: [String]

        init(url: URL, bytes: [UInt8], reversal: MarkdownReferences.Reversal, wikiTargets: [String] = []) {
            self.url = url
            digest = Data(SHA256.hash(data: bytes))
            self.reversal = reversal
            self.wikiTargets = wikiTargets
        }
    }

    /// A locked note a move couldn't open, by its bytes on disk: once unlocked, it can be edited where it landed.
    struct LockedNote: Sendable, Equatable {
        let url: URL
        let digest: Data

        init?(url: URL) {
            guard let data = try? Data(contentsOf: url) else {
                return nil
            }
            self.url = url
            digest = Data(SHA256.hash(data: data))
        }
    }

    /// A file a transfer made, an image copied beside a note, as it made it, and the folder of the note it's for.
    public struct LandedFile: Sendable, Equatable {
        public let url: URL
        let digest: Data
        let noteFolder: URL

        init?(url: URL, noteFolder: URL) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return nil
            }
            self.url = url
            digest = Data(SHA256.hash(data: data))
            self.noteFolder = noteFolder
        }

        fileprivate init(url: URL, digest: Data, noteFolder: URL) {
            self.url = url
            self.digest = digest
            self.noteFolder = noteFolder
        }

        /// Whether it still holds what the transfer copied there.
        var isUnchanged: Bool {
            LandedFile(url: url, noteFolder: noteFolder)?.digest == digest
        }
    }

    /// An image a move took along, from where it was to where it landed, as the file it was there, and the folder of the
    /// note it went with.
    public struct MovedFile: Sendable, Equatable {
        let origin: URL
        let landing: URL
        let identity: FileIdentity?
        let noteFolder: URL

        init(origin: URL, landing: URL, noteFolder: URL) {
            self.origin = origin
            self.landing = landing
            identity = FileIdentity(of: landing)
            self.noteFolder = noteFolder
        }
    }

    /// One file of a copy, as the copy left it: its size and when it last changed, so an edit or addition since shows,
    /// and a note's digest, so one written back as it was (its rewrite undone) still matches.
    struct ItemStamp: Sendable, Equatable {
        let size: Int?
        let modified: Date?
        var digest: Data?
    }

    /// What a transfer did, for undoing it (`undo(_:trash:)`).
    public struct Undo: Sendable, Equatable {
        public let mode: Mode
        /// Where the item was, and where it landed.
        public let item: URL
        public let destination: URL
        /// The notes the transfer landed and read, whose references undoing puts back where it rewrote them.
        let notes: [LandedNote]
        /// The locked notes a move landed without their key.
        let locked: [LockedNote]
        /// Whether it moved or copied a locked note without its key.
        package let landedLocked: Bool
        let copies: [LandedFile]
        /// The images a move took along rather than copying (`TransferPlan.add`).
        let moved: [MovedFile]
        /// Folders made to hold `copies` and `moved`, removed once empty.
        let folders: [URL]
        /// What the item, a symbolic link, led to before the transfer re-aimed it (`reaim`), and after.
        let linkTarget: String?
        let landedLinkTarget: String?
        /// For a copy, everything in it as it landed, by its path in the copy (`""` for the copy itself).
        let tree: [String: ItemStamp]
        /// Which file a move landed, so another put in its place since isn't taken for it.
        let landedIdentity: FileIdentity?
        /// The notes a moved folder held as it landed: one added since would go back with it unread, its links from
        /// there broken.
        let landedMarkdown: Set<String>?
        /// The workspace's folder, when its notes' wiki links by name were followed, for what their names lead to as
        /// they go back.
        let root: URL?

        /// The notes undoing a move reads, whose key it needs; a copy only goes to the Trash.
        package var readNotes: [URL] {
            mode == .move ? notes.map(\.url) : []
        }
    }

    /// Undoes `undo`'s transfer, and returns the notes whose links couldn't be put back, as when one changed while it
    /// went, or were put back by a wiki name another file took since: a move goes back where it was, its rewritten notes
    /// as they were, the images it took along back where they were (copied back where a note there shows one now), its
    /// image copies to the Trash unless one of those notes still shows them; a copy goes to the Trash,
    /// the copies it made outside it with it. Image copies changed since stay. Nothing is touched when something it left
    /// is gone, changed, or in the way. Blocks while it reads and moves, so call it off the main actor.
    @discardableResult
    public static func undo(_ undo: Undo, trash: any FileTrashing, rewrites: RewriteExpectations? = nil) throws -> [URL] {
        guard FileNames.exists(undo.destination) else {
            throw FileUndoError.gone(undo.destination)
        }
        let keys = rewrites?.keys
        switch undo.mode {
        case .copy:
            // Anything added to the copy, or changed in it, since would go with it.
            guard matches(undo.tree, at: undo.destination, keys: keys) else {
                if let locked = undo.notes.first(where: { MarkdownFileStore.isLocked($0.url, to: keys) }) {
                    throw FileUndoError.locked(locked.url)
                }
                throw FileUndoError.changed(undo.destination)
            }
            _ = try trash.trash(undo.destination)
            discard(undo.copies.filter { !isInside($0.url, undo.destination) }, folders: undo.folders, trash: trash, keys: keys)
            return []
        case .move:
            return try undoMove(undo, trash: trash, rewrites: rewrites)
        }
    }

    private static func undoMove(_ undo: Undo, trash: any FileTrashing, rewrites: RewriteExpectations?) throws -> [URL] {
        let keys = rewrites?.keys
        try checkMove(undo, keys: keys)
        // The images first, so a note open as it goes back finds them there; forward again should it not go.
        let back = putBack(undo.moved, besides: undo.destination, root: undo.root, keys: keys)
        do {
            try CoordinatedFiles.move(undo.destination, to: undo.item)
        } catch {
            for image in back.moved {
                try? CoordinatedFiles.move(image.origin, to: image.landing)
            }
            for copy in back.copied {
                try? CoordinatedFiles.delete(copy) { try FileManager.default.removeItem(at: $0) }
            }
            throw error
        }
        var unrestored: [URL] = []
        if let linkTarget = undo.linkTarget, !retarget(undo.item, to: linkTarget) {
            unrestored.append(undo.item)
        }
        let (left, misnamed) = restoreNotes(of: undo, rewrites: rewrites)
        unrestored += left
        if !back.isComplete {
            unrestored.append(undo.item)
        }
        // A note left rewritten still shows the copies beside it.
        if unrestored.isEmpty {
            let copies = undo.copies.map { copy in
                LandedFile(
                    url: returned(copy.url, from: undo.destination, to: undo.item),
                    digest: copy.digest,
                    noteFolder: returned(copy.noteFolder, from: undo.destination, to: undo.item)
                )
            }
            let folders = undo.folders.map { returned($0, from: undo.destination, to: undo.item) }
            discard(copies, folders: folders, besides: undo.item, root: undo.root, trash: trash, keys: keys)
        }
        return unrestored + misnamed
    }

    /// Puts back the references `undo`'s move rewrote in its notes, once they're back; returns those left rewritten (one
    /// changed since, or that won't write), and those put back by a wiki name that leads elsewhere now (a new note took
    /// it), which are reported, though they show no copy beside them.
    private static func restoreNotes(of undo: Undo, rewrites: RewriteExpectations?) -> (unrestored: [URL], misnamed: [URL]) {
        // The move undone, for what a wiki link put back by name leads to now.
        let undone = undo.root.map { LinkFollower.Move(old: undo.destination, new: undo.item, root: $0) }
        var unrestored: [URL] = []
        var misnamed: [URL] = []
        for note in undo.notes where !note.reversal.isEmpty {
            let back = returned(note.url, from: undo.destination, to: undo.item)
            guard let file = try? MarkdownFileStore.read(back, keys: rewrites?.keys), Data(SHA256.hash(data: file.source.bytes)) == note.digest else {
                unrestored.append(back)
                continue
            }
            let bytes = note.reversal.undo(file.source.bytes)
            rewrites?.expect(
                rewriting: file.source.bytes, into: bytes, at: back, renames: note.reversal.renames, isLocked: file.form.key != nil
            )
            if (try? MarkdownFileStore.write(bytes, as: file.form, to: back, expecting: LinkFollower.expectation(for: file))) == nil {
                unrestored.append(back)
            } else if undone.map({ !note.wikiTargets.allSatisfy($0.wikiLeadsToItem) }) == true {
                misnamed.append(back)
            }
        }
        return (unrestored, misnamed)
    }

    /// Refuses a move's undo when anything it would touch isn't as the move left it.
    private static func checkMove(_ undo: Undo, keys: NoteKeyring?) throws {
        guard undo.landedIdentity?.isSame(as: FileIdentity(of: undo.destination)) != false else {
            throw FileUndoError.gone(undo.destination)
        }
        if let landed = undo.landedMarkdown {
            // A note renamed only in case is the same note where the volume doesn't tell case apart.
            let keys = try? undo.destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            let fold: (Set<String>) -> Set<String> = keys?.volumeSupportsCaseSensitiveNames == true ? { $0 } : { Set($0.map { $0.lowercased() }) }
            guard fold(Set(markdownFiles(in: undo.destination))) == fold(landed) else {
                throw FileUndoError.changed(undo.destination)
            }
        }
        let folder = undo.item.deletingLastPathComponent()
        guard FileNames.exists(folder) else {
            throw FileUndoError.gone(folder)
        }
        guard !FileNames.isTaken(undo.item, excluding: undo.destination) else {
            throw FileUndoError.placeTaken(undo.item)
        }
        try checkMoved(undo.moved)
        // A link is still the one the move left, not a file that took its place, which re-aiming would replace.
        if undo.linkTarget != nil, (try? FileManager.default.destinationOfSymbolicLink(atPath: undo.destination.path)) != undo.landedLinkTarget {
            throw FileUndoError.changed(undo.destination)
        }
        try checkNotes(of: undo, keys: keys)
    }

    private static func checkNotes(of undo: Undo, keys: NoteKeyring?) throws {
        // A note edited since, moved back, would lose the edit where it's rewritten, and break what the edit points at
        // from where it landed (an image pasted beside it). Each is read again once back, as moving it may have changed
        // what its stamp says, and so as not to hold them all at once.
        for note in undo.notes {
            guard FileNames.exists(note.url) else {
                throw FileUndoError.gone(note.url)
            }
            guard digest(of: note.url, keys: keys) == note.digest else {
                guard !MarkdownFileStore.isLocked(note.url, to: keys) else {
                    throw FileUndoError.locked(note.url)
                }
                throw FileUndoError.changed(note.url)
            }
        }
        for note in undo.locked where LockedNote(url: note.url) != note {
            throw FileNames.exists(note.url) ? FileUndoError.changed(note.url) : .gone(note.url)
        }
    }

    /// Refuses a move's undo when an image it took along isn't the one it moved, or has no place to go back to.
    private static func checkMoved(_ moved: [MovedFile]) throws {
        for image in moved {
            guard let identity = FileIdentity(of: image.landing), image.identity?.isSame(as: identity) != false else {
                throw FileUndoError.gone(image.landing)
            }
            guard FileNames.exists(image.origin.deletingLastPathComponent()) else {
                throw FileUndoError.gone(image.origin.deletingLastPathComponent())
            }
            guard !FileNames.isTaken(image.origin, excluding: image.landing) else {
                throw FileUndoError.placeTaken(image.origin)
            }
        }
    }

    /// Everything at `url`, a file or a folder, by its path there, as it is now: each file's size and date, and each
    /// folder by its being there, as Finder dates a folder it merely shows (writing its `.DS_Store`, left out too). A
    /// symbolic link is itself alone, unfollowed. A note's digest is read, unless it's `known`, by its path there, as a
    /// copy's are from what it wrote; not inside a package or a tool's folder (`unwalkedFolders`) within `url`, whose
    /// notes a transfer of `url` doesn't rewrite, but which a copy takes whole, so what changes in them since would go
    /// with its undo too.
    static func tree(of url: URL, digests: Bool = true, known: [String: Data] = [:], keys: NoteKeyring? = nil) -> [String: ItemStamp] {
        let resourceKeys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        func stamp(_ url: URL, at path: String, reading digests: Bool) -> ItemStamp {
            let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: Set(resourceKeys))
            guard values?.isDirectory != true || values?.isSymbolicLink == true else {
                return ItemStamp(size: nil, modified: nil)
            }
            var stamp = ItemStamp(size: values?.fileSize, modified: values?.contentModificationDate)
            if digests, values?.isSymbolicLink != true, MarkdownFileTypes.isMarkdown(url), (values?.fileSize ?? .max) <= maxRewrittenFileSize {
                stamp.digest = known[path] ?? digest(of: url, keys: keys)
            }
            return stamp
        }
        var tree = ["": stamp(url, at: "", reading: digests)]
        let isLink = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        guard !isLink, let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: resourceKeys) else {
            return tree
        }
        // The level of the package or tool's folder being listed, whose insides follow it, until one at its level or above.
        var opaqueLevel: Int?
        for case let inside as URL in enumerator where inside.lastPathComponent != ".DS_Store" {
            if let level = opaqueLevel, enumerator.level <= level {
                opaqueLevel = nil
            }
            let path = relativePath(of: inside, from: url)
            tree[path] = stamp(inside, at: path, reading: digests && opaqueLevel == nil)
            if opaqueLevel == nil, unwalkedFolders.contains(inside.lastPathComponent)
                || (try? inside.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                opaqueLevel = enumerator.level
            }
        }
        return tree
    }

    /// Whether `recorded`, a copy's tree as it landed, still describes what's at `url`: each file's size and date as
    /// they were, or a note's contents, rewritten and written back as it was.
    static func matches(_ recorded: [String: ItemStamp], at url: URL, keys: NoteKeyring?) -> Bool {
        let now = tree(of: url, digests: false)
        guard Set(now.keys) == Set(recorded.keys) else {
            return false
        }
        return now.allSatisfy { path, stamp in
            guard let was = recorded[path], stamp.size != was.size || stamp.modified != was.modified else {
                return true
            }
            return was.digest != nil && digest(of: path.isEmpty ? url : url.appendingPathComponent(path), keys: keys) == was.digest
        }
    }

    /// The files the notes in `folder` show, each by its identity: a later transfer landing a note there takes a copy
    /// already there for its own (`TransferPlan.landingPlace`). Notes a read would hold up (a pipe, one too large, one
    /// iCloud Drive evicted) are left out, as search leaves them, as are ones that name none of `names`.
    private static func shownFiles(byNotesIn folder: URL, naming names: Set<String>, besides excluded: URL?, keys: NoteKeyring?) -> [FileIdentity] {
        var shown: [FileIdentity] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let note = folder.appendingPathComponent(name)
            guard note.standardizedFileURL.path != excluded?.standardizedFileURL.path else {
                continue
            }
            var info = stat()
            guard MarkdownFileTypes.isMarkdown(note), stat(note.path, &info) == 0, WorkspaceSearcher.isReadable(info),
                  let read = try? MarkdownFileStore.read(note, keys: keys) else {
                continue
            }
            // In any case, as a volume that ignores it finds the file however its name is spelled.
            guard let text = String(bytes: read.source.bytes, encoding: .utf8)?.lowercased(),
                  names.contains(where: { text.contains($0) }) else {
                continue
            }
            for source in MarkdownReferences.shownSources(in: MarkdownParser.parse(read.source)) {
                if let file = localFile(source, in: folder), let identity = FileIdentity(of: file) {
                    shown.append(identity)
                }
            }
        }
        return shown
    }

    private static func digest(of note: URL, keys: NoteKeyring?) -> Data? {
        (try? MarkdownFileStore.read(note, keys: keys)).map { Data(SHA256.hash(data: $0.source.bytes)) }
    }

    /// What `putBack` did: the images it moved back, the copies it made where they were, and whether each is back.
    private struct PutBack {
        var moved: [MovedFile] = []
        var copied: [URL] = []
        var isComplete = true
    }

    /// Moves each of `moved` back where it was, before `note`, the one it went with, goes back; or copies it back where
    /// another note shows it now (`unshown`), or where it won't move.
    private static func putBack(_ moved: [MovedFile], besides note: URL, root: URL?, keys: NoteKeyring?) -> PutBack {
        var done = PutBack()
        let free = unshown(moved.map { ($0.landing, $0.noteFolder) }, besides: note, root: root, keys: keys)
        for image in moved {
            if free.contains(image.landing), (try? CoordinatedFiles.move(image.landing, to: image.origin)) != nil {
                done.moved.append(image)
            } else if (try? CoordinatedFiles.copy(image.landing, to: image.origin)) != nil {
                done.copied.append(image.origin)
            } else {
                done.isComplete = false
            }
        }
        return done
    }

    /// Of `files`, each made or moved for a note in its `noteFolder`, those no note but `note` may show now: none in the
    /// workspace at `root`, where a move within one knows it (`unshared`), as a note anywhere in it may have come to show
    /// one since; otherwise none in the folder it was made for (`shownFiles`), the other workspace's notes beside it.
    /// Either way, notes it can't read count as showing none.
    private static func unshown(_ files: [(url: URL, noteFolder: URL)], besides note: URL?, root: URL?, keys: NoteKeyring?) -> Set<URL> {
        if let root {
            return unshared(Set(files.map(\.url)), besides: note ?? root, in: root, skippingUnread: true, keys: keys)
        }
        var free: Set<URL> = []
        for (folder, group) in Dictionary(grouping: files, by: \.noteFolder) {
            let shown = shownFiles(byNotesIn: folder, naming: shortNames(of: group.map(\.url)), besides: note, keys: keys)
            free.formUnion(group.map(\.url).filter { FileIdentity(of: $0).map(shown.contains) != true })
        }
        return free
    }

    /// The longest run of ASCII letters and digits in each of `files`' names, which every spelling of it holds,
    /// percent-encoded or as an HTML entity (`shownFiles`).
    private static func shortNames(of files: [URL]) -> Set<String> {
        Set(files.map { file -> String in
            let runs = file.lastPathComponent.lowercased().split(whereSeparator: { (character: Character) in
                !character.isLetter && !character.isNumber || !character.isASCII
            })
            return runs.max { $0.count < $1.count }.map(String.init) ?? file.lastPathComponent.lowercased()
        })
    }

    /// Trashes each of `copies` still as copied and shown by no note but `note` (`unshown`), then removes `folders` left
    /// empty, deepest first.
    private static func discard(
        _ copies: [LandedFile],
        folders: [URL],
        besides note: URL? = nil,
        root: URL? = nil,
        trash: any FileTrashing,
        keys: NoteKeyring?
    ) {
        let free = unshown(copies.map { ($0.url, $0.noteFolder) }, besides: note, root: root, keys: keys)
        for copy in copies where copy.isUnchanged && free.contains(copy.url) {
            _ = try? trash.trash(copy.url)
        }
        folders.reversed().forEach(CoordinatedFiles.removeIfEmpty)
    }

    /// Where `url`, `destination` or inside it, is once `destination` went back to `item`.
    private static func returned(_ url: URL, from destination: URL, to item: URL) -> URL {
        if url.standardizedFileURL.path == destination.standardizedFileURL.path {
            return item
        }
        return isInside(url, destination) ? item.appendingPathComponent(relativePath(of: url, from: destination)) : url
    }
}
