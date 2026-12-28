import CryptoKit
import Foundation

/// A note made ready to share: a person it's shared with gets the note and the files it shows from its folder or below,
/// and may change them (`WorkspaceSync.queueShareMembership`), so every file it shows that its share can't hold as it
/// is gets a copy of its own beside the note.
extension AssetAwareMover {
    struct SharingCopies: Sendable, Equatable {
        /// How many files were copied into `assets` beside the note.
        let count: Int
        /// Whether every link to a file copied leads to its copy: one the re-parse check refused still leads to the
        /// original, which the share leaves out or lets others change.
        let isComplete: Bool
        /// The copies the note's links now lead to.
        var files: Set<URL> = []
        /// The names of the files the note shows that its people don't get (`LeftOut`), or that are outside the workspace or
        /// too large to sync.
        var leftOut: [String] = []
        /// The files copied.
        fileprivate var reached: Set<FileNode> = []
    }

    /// What a note's share goes without, as other people named it, or may have (`SharedLinks`), or as sync keeps no record
    /// of it, so nothing tells who did: the links, by `SharedMedia.Link.name`, and the files.
    struct LeftOut: Sendable {
        var links: Set<String> = []
        var files: Set<URL> = []
    }

    /// Copies into `assets` beside `note`, in the workspace at `root`, each file it shows that is above its folder, in
    /// `otherShares`, or one anything else in the workspace may show (`unshared`, which takes every one to be while a
    /// note in `unsavedNotes` is there), then points the note's links at the copies; those `leavingOut` holds, and those
    /// outside `root`, stay as they are. `madeEarlier`, the copies an attempt to share it that failed later made, are its
    /// own unless a saved note shows them: the unsaved notes' caution would copy them again at each attempt. None takes a
    /// name in `reserved`. Throws, with
    /// the copies taken back, when the note can't be read or rewritten, as when it changed meanwhile. `keys` open it in
    /// place of `rewrites`'s, which a relock takes. Blocks: call it off the main actor.
    static func copyForSharing(
        _ note: URL,
        in root: URL,
        otherShares: Set<URL>,
        leavingOut: LeftOut = LeftOut(),
        unsavedNotes: [URL] = [],
        madeEarlier: Set<URL> = [],
        reserved: LinkedNames? = nil,
        rewrites: RewriteExpectations? = nil,
        keys: NoteKeyring? = nil
    ) throws -> SharingCopies {
        let keys = keys ?? rewrites?.keys
        guard let (document, contents) = TravellingDocument.read(note, landing: note, keys: keys) else {
            guard !MarkdownFileStore.isLocked(note, to: keys) else {
                throw MarkdownFileError.locked
            }
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: note])
        }
        let folder = document.originDirectory
        let (shown, leftOut) = shownFiles(of: document, in: root, leavingOut: leavingOut)
        let shared = Set(otherShares.compactMap(FileNode.init(of:)))
        let inside = Set(shown.values.filter { isReallyInside($0, folder) })
        let earlierNodes = Set(madeEarlier.compactMap(FileNode.init(of:)))
        let earlier = inside.filter { FileNode(of: $0).map(earlierNodes.contains) ?? false }
        let ownEarlier = earlier.isEmpty ? [] : unshared(earlier, besides: note, in: root, skippingUnread: true, keys: keys)
        let own = unshared(inside, besides: note, in: root, unsaved: unsavedNotes, keys: keys).union(ownEarlier)
        let mine = Set(own.compactMap(FileNode.init(of:)))
        let needed = shown.filter { node, file in !inside.contains(file) || shared.contains(node) || !mine.contains(node) }
        guard !needed.isEmpty else {
            return SharingCopies(count: 0, isComplete: true, leftOut: leftOut)
        }
        var copies: [FileNode: AssetImporter.Imported] = [:]
        do {
            for (node, file) in needed.sorted(by: { $0.value.path < $1.value.path }) {
                copies[node] = try AssetImporter.copyFile(file, into: folder, claim: reserved, key: contents.key)
            }
            var made = try pointAtCopies(document, contents, copies, rewrites: rewrites, keys: keys)
            // A link that couldn't be rewritten leads to what the share can't hold still.
            let unreached = needed.filter { node, file in !made.reached.contains(node) && (!inside.contains(file) || shared.contains(node)) }
            made.leftOut = (leftOut + unreached.values.map(\.lastPathComponent)).sorted()
            return made
        } catch {
            AssetImporter.discard(Array(copies.values))
            throw error
        }
    }

    /// The files `document` shows that its share may hold, and the names of the others, one for each. A share holds none
    /// shown by a whole path or a `file:` URL.
    private static func shownFiles(
        of document: TravellingDocument, in root: URL, leavingOut: LeftOut
    ) -> (shown: [FileNode: URL], leftOut: [String]) {
        let files = Set(leavingOut.files.compactMap(FileNode.init(of:)))
        var (shown, leftOut): ([FileNode: URL], [FileNode: String]) = ([:], [:])
        for source in document.shownSources.sorted() {
            let local = localFile(source, in: document.originDirectory)
            guard let file = local ?? wholePath(source, in: document.originDirectory), let size = shownSize(of: file),
                  let node = FileNode(of: file) else {
                continue
            }
            let isTheirs = files.contains(node) || SharedMedia.name(of: source).map(leavingOut.links.contains) == true
            if local == nil || size > WorkspaceScanner.maximumBytes || isTheirs || !isReallyInside(file, root) {
                leftOut[node] = file.lastPathComponent
            } else if shown[node] == nil {
                shown[node] = file
            }
        }
        return (shown, leftOut.filter { shown[$0.key] == nil }.values.sorted())
    }

    private static func wholePath(_ source: String, in folder: URL) -> URL? {
        guard case .file(let file)? = ImageReference(source: source, relativeTo: folder) else {
            return nil
        }
        return file
    }

    /// Rewrites the note's links to the files in `copies` to lead to the copies, written over only what was read; the
    /// copies no link leads to then go.
    private static func pointAtCopies(
        _ document: TravellingDocument,
        _ contents: TravellingDocument.Contents,
        _ copies: [FileNode: AssetImporter.Imported],
        rewrites: RewriteExpectations?,
        keys: NoteKeyring?
    ) throws -> SharingCopies {
        let folder = document.originDirectory
        var copyOf: [String: FileNode] = [:]
        let rewrite = MarkdownReferences.rewrite(contents.bytes, parsed: contents.parsed) { destination in
            guard let file = localFile(destination, in: folder), let node = FileNode(of: file), let copy = copies[node] else {
                return nil
            }
            copyOf[destination] = node
            return copy.source + splitPath(destination.trimmingCharacters(in: .whitespaces)).suffix
        }
        let skipped = Set(rewrite.skipped)
        let used = Set(copyOf.filter { !skipped.contains($0.key) }.values)
        guard rewrite.isChanged, !used.isEmpty else {
            AssetImporter.discard(Array(copies.values))
            return SharingCopies(count: 0, isComplete: false)
        }
        let current = try MarkdownFileStore.read(document.origin, keys: keys)
        guard SHA256.hash(data: current.source.bytes) == document.digest else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: document.origin])
        }
        rewrites?.expect(
            rewriting: current.source.bytes, into: rewrite.bytes, at: document.origin, renames: rewrite.renames,
            isLocked: current.form.key != nil
        )
        try MarkdownFileStore.write(rewrite.bytes, as: current.form, to: document.origin, expecting: LinkFollower.expectation(for: current))
        AssetImporter.discard(copies.filter { !used.contains($0.key) }.map(\.value))
        let files = Set(copies.filter { used.contains($0.key) }.compactMap { $0.value.copy })
        return SharingCopies(count: used.count, isComplete: used.count == copies.count && skipped.isEmpty, files: files, reached: used)
    }
}
