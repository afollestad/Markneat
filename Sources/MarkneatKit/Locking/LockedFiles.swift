import Foundation

/// A workspace's locked files. Reads each note's and image's start, so call it off the main actor.
public enum LockedFiles {
    /// What `reseal` left as it was.
    public struct Left: Equatable, Sendable {
        /// Files under an earlier password that couldn't be sealed again.
        public var failed: [URL] = []
        /// Evicted notes and images: whether any is locked takes downloading it.
        public var evicted: [URL] = []
        /// Folders that couldn't be reached, or that hold something unreadable.
        public var folders: [URL] = []

        public init() {}

        /// What each folder left; a file found twice, by an alias or in a folder inside another, counts once.
        package init(_ parts: [Left]) {
            failed = Self.once(parts.flatMap(\.failed))
            evicted = Self.once(parts.flatMap(\.evicted))
            folders = Self.once(parts.flatMap(\.folders))
        }

        private static func once(_ files: [URL]) -> [URL] {
            var seen: Set<String> = []
            return files.count < 2 ? files : files.filter { seen.insert($0.canonicalFilePath).inserted }
        }
    }

    private struct Found {
        var here: [URL] = []
        var evicted: [URL] = []
        var isComplete = true
    }

    /// The locked notes in `root`, whosever key they're under, less those evicted.
    public static func notes(in root: URL) -> [URL] {
        files(in: root).here.filter { MarkdownFileTypes.isMarkdown($0) && MarkdownFileStore.isLocked($0) }
    }

    /// What the key that opens the note at `note` is made with; `nil` for a plain one. Of a deleted one, that of `kept`,
    /// the key its open session still holds.
    public static func parameters(of note: URL, keeping kept: NoteKey? = nil) throws -> NoteKeyParameters? {
        do {
            let data = try Data(contentsOf: note)
            return LockedNoteEnvelope.isLocked(data) ? try LockedNoteEnvelope.parameters(of: data) : nil
        } catch CocoaError.fileReadNoSuchFile {
            return kept?.parameters
        }
    }

    public static func opens(_ note: URL, with key: NoteKey) -> Bool {
        (try? LockedNoteEnvelope.open(Data(contentsOf: note), with: key)) != nil
    }

    /// Seals with `key` the notes and images in `root` that are under one of `earlier`, as a password that replaced them
    /// asks, and returns what it left. `keys` opens them, and holds `key` too, or a note open meanwhile would lock.
    /// Only on the device that changes the password: a note is sealed differently each time, so two devices' would
    /// conflict.
    public static func reseal(in root: URL, from earlier: Set<NoteKeyParameters>, with key: NoteKey, keys: NoteKeyring) -> Left {
        // A note may show images from a hidden folder, as `.attachments`, which locking it sealed too.
        let files = files(in: root, hidden: true)
        var left = Left()
        var readsAll = files.isComplete
        left.evicted = files.evicted
        left.failed = files.here.filter { url in
            guard let isSealed = reseals(url, from: earlier, with: key, keys: keys) else {
                readsAll = false
                return false
            }
            return !isSealed
        }
        left.folders = readsAll ? [] : [root]
        return left
    }

    /// As `reseal(in:from:with:keys:)`, for a file whose folder can't be listed.
    public static func reseal(_ file: URL, from earlier: Set<NoteKeyParameters>, with key: NoteKey, keys: NoteKeyring) -> Left {
        var left = Left()
        left.failed = reseals(file, from: earlier, with: key, keys: keys) == true ? [] : [file]
        return left
    }

    /// Whether nothing more is to be done for `url`; `nil` when it can't be read.
    private static func reseals(_ url: URL, from earlier: Set<NoteKeyParameters>, with key: NoteKey, keys: NoteKeyring) -> Bool? {
        guard let isLocked = isLocked(url) else {
            return nil
        }
        guard isLocked, let start = LockHeader.start(of: url, count: 1_024), mayBeSealed(start, underOneOf: earlier) else {
            return true
        }
        do {
            if MarkdownFileTypes.isMarkdown(url) {
                try MarkdownFileStore.convert(url) { data in
                    guard LockedNoteEnvelope.isLocked(data), earlier.contains(try LockedNoteEnvelope.parameters(of: data)) else {
                        return nil
                    }
                    return try LockedNoteEnvelope.seal(try MarkdownFileStore.opened(data, with: keys).contents, with: key)
                }
            } else {
                try MarkdownFileStore.convert(url) { data in
                    guard LockedImageEnvelope.isLocked(data), earlier.contains(try LockedImageEnvelope.parameters(of: data)) else {
                        return nil
                    }
                    return try LockedImageEnvelope.seal(try LockedImageEnvelope.opened(data, with: keys).contents, with: key)
                }
            }
            return true
        } catch NoteLockError.damaged, NoteLockError.newerVersion, NoteLockError.cannotOpen {
            // No password opens it here, the old one either, and trying again won't help.
            return true
        } catch {
            return false
        }
    }

    /// By a file's `start`, which holds its header: at each unlock, most are under the password already, and large.
    private static func mayBeSealed(_ start: Data, underOneOf earlier: Set<NoteKeyParameters>) -> Bool {
        let isNote = LockedNoteEnvelope.isLocked(start)
        let parameters = try? isNote ? LockedNoteEnvelope.parameters(of: start) : LockedImageEnvelope.parameters(of: start)
        return parameters.map(earlier.contains) == true
    }

    /// `nil` for a note or image that can't be read, as another account's on a shared drive.
    private static func isLocked(_ url: URL) -> Bool? {
        if MarkdownFileTypes.isMarkdown(url) {
            return LockHeader.start(of: url, count: LockedNoteEnvelope.detectionLength).map(LockedNoteEnvelope.isLocked)
        }
        if AssetImporter.isLockable(url) {
            return LockHeader.start(of: url, count: LockedImageEnvelope.detectionLength).map(LockedImageEnvelope.isLocked)
        }
        return false
    }

    private static func files(in root: URL, hidden: Bool = false) -> Found {
        let listing = LinkFollower.listing(of: root, skipping: AssetAwareMover.unwalkedFolders, hidden: hidden)
        var files = Found(isComplete: listing.isComplete)
        for place in listing.files {
            let url = root.appendingPathComponent(place.joined(separator: "/"))
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                // Deleted since it was listed.
                files.isComplete = files.isComplete && errno == ENOENT
                continue
            }
            // Reading an evicted one would download it.
            if info.st_flags & UInt32(SF_DATALESS) == 0 {
                files.here.append(url)
            } else if MarkdownFileTypes.isMarkdown(url) || AssetImporter.isLockable(url) {
                files.evicted.append(url)
            }
        }
        return files
    }
}
