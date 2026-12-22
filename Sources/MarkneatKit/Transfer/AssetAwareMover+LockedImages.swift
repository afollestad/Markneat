import Foundation

/// A locked note's images, sealed with it. One that a note anyone can read also shows stays readable, as sealing it would
/// break that note.
extension AssetAwareMover {
    /// What locking a note does to the images it shows from disk, less those sealed already.
    public struct LockableImages: Sendable, Equatable {
        public let sealed: [URL]
        /// Those that stay readable: something not locked may show them, or they're outside the workspace.
        public let readable: [URL]
    }

    /// What `sealImages(of:in:unsaved:keys:)` would do to the images of the note at `note`, locked yet or not, in the
    /// workspace at `root`. While a note in `unsaved` is in the workspace, or something there can't be read, every image
    /// stays readable (`unshared`). Blocks while it reads the workspace's notes, so call it off the main actor.
    public static func lockableImages(of note: URL, in root: URL, unsaved: [URL], keys: NoteKeyring?) throws -> LockableImages {
        lockableImages(shownBy: try MarkdownFileStore.read(note, keys: keys), at: note, in: root, unsaved: unsaved, keys: keys)
    }

    /// Seals the images only locked notes show, of those the locked note at `note` shows, with its key, and returns those
    /// left readable. Once the note itself is sealed, and at each unlock, for those an earlier try or a crash left, or
    /// that a plain note no longer shows. A plain note's are left as they are. Throws `MarkdownFileError.locked` when
    /// `keys` lacks the note's key. Blocks as `lockableImages(of:in:unsaved:keys:)` does.
    @discardableResult
    public static func sealImages(of note: URL, in root: URL, unsaved: [URL], keys: NoteKeyring) throws -> [URL] {
        let file = try MarkdownFileStore.read(note, keys: keys)
        guard let key = file.form.key else {
            return []
        }
        let images = lockableImages(shownBy: file, at: note, in: root, unsaved: unsaved, keys: keys)
        let failed = images.sealed.filter { image in
            (try? MarkdownFileStore.convert(image) { data in
                guard !LockedImageEnvelope.isLocked(data) else {
                    return nil
                }
                let sealed = try LockedImageEnvelope.seal(data, with: key)
                // The only copy left once it's written, so it must open.
                guard try LockedImageEnvelope.open(sealed, with: key) == data else {
                    throw NoteLockError.cannotOpen
                }
                return sealed
            }) == nil
        }
        return images.readable + failed
    }

    /// Writes the sealed images the note at `note` shows in the workspace at `root` back as they were, once its lock is
    /// removed, and returns those `keys` couldn't open or that couldn't be written. A note still locked keeps its own
    /// sealed.
    @discardableResult
    public static func openImages(of note: URL, in root: URL, keys: NoteKeyring) throws -> [URL] {
        let file = try MarkdownFileStore.read(note, keys: keys)
        guard file.form.key == nil else {
            return []
        }
        return shownImages(by: file, at: note).filter { image in
            guard isReallyInside(image, root) else {
                return false
            }
            // One it can't read may be sealed.
            guard let start = LockHeader.start(of: image, count: LockedImageEnvelope.detectionLength) else {
                return true
            }
            guard LockedImageEnvelope.isLocked(start) else {
                return false
            }
            return (try? MarkdownFileStore.convert(image) { data in
                LockedImageEnvelope.isLocked(data) ? try LockedImageEnvelope.opened(data, with: keys).contents : nil
            }) == nil
        }
    }

    /// The web images the note at `note` shows, whose copies in the cache would tell what it holds.
    public static func remoteImages(of note: URL, keys: NoteKeyring) throws -> [URL] {
        remoteImages(in: MarkdownParser.parse(try MarkdownFileStore.read(note, keys: keys).source))
    }

    public static func remoteImages(in document: MarkdownDocument) -> [URL] {
        MarkdownReferences.shownSources(in: document).sorted().compactMap { source in
            guard case .remote(let url) = ImageReference(source: source, relativeTo: nil) else {
                return nil
            }
            return url
        }
    }

    private static func lockableImages(
        shownBy file: LoadedMarkdownFile, at note: URL, in root: URL, unsaved: [URL], keys: NoteKeyring?
    ) -> LockableImages {
        let images = shownImages(by: file, at: note).filter { image in
            // Reading an evicted one would download it, holding up the lock prompt.
            var info = stat()
            let isEvicted = stat(image.path, &info) == 0 && info.st_flags & UInt32(SF_DATALESS) != 0
            return isEvicted || !LockedImageEnvelope.isLocked(image)
        }
        let candidates = images.filter { isReallyInside($0, root) }
        let own = unshared(Set(candidates), besides: note, in: root, unsaved: unsaved, skippingLocked: true, keys: keys)
        return LockableImages(sealed: images.filter(own.contains), readable: images.filter { !own.contains($0) })
    }

    /// The image files `file`, the note at `note`, shows, as the app finds them (`ImageReference`), each once.
    private static func shownImages(by file: LoadedMarkdownFile, at note: URL) -> [URL] {
        var seen: Set<FileNode> = []
        return MarkdownReferences.shownSources(in: MarkdownParser.parse(file.source)).sorted().compactMap { source in
            guard case .file(let url) = ImageReference(source: source, relativeTo: note.deletingLastPathComponent()),
                  AssetImporter.isLockable(url), let node = FileNode(of: url), seen.insert(node).inserted else {
                return nil
            }
            return url
        }
    }
}
