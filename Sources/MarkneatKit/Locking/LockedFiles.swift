import Foundation

/// A workspace's locked files. Reads each note's and image's start, so call it off the main actor.
public enum LockedFiles {
    /// The locked notes in `root`, whosever key they're under, less those evicted.
    public static func notes(in root: URL) -> [URL] {
        files(in: root).filter { MarkdownFileTypes.isMarkdown($0) && MarkdownFileStore.isLocked($0) }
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
    /// asks, and returns those it couldn't. `keys` opens them, and holds `key` too, or a note open meanwhile would lock.
    /// Only on the device that changes the password: a note is sealed differently each time, so two devices' would
    /// conflict.
    public static func reseal(in root: URL, from earlier: Set<NoteKeyParameters>, with key: NoteKey, keys: NoteKeyring) -> [URL] {
        files(in: root).filter { url in
            do {
                if MarkdownFileTypes.isMarkdown(url), MarkdownFileStore.isLocked(url) {
                    try MarkdownFileStore.convert(url) { data in
                        guard LockedNoteEnvelope.isLocked(data), earlier.contains(try LockedNoteEnvelope.parameters(of: data)) else {
                            return nil
                        }
                        return try LockedNoteEnvelope.seal(try MarkdownFileStore.opened(data, with: keys).contents, with: key)
                    }
                } else if AssetImporter.isLockable(url), LockedImageEnvelope.isLocked(url) {
                    try MarkdownFileStore.convert(url) { data in
                        guard LockedImageEnvelope.isLocked(data), earlier.contains(try LockedImageEnvelope.parameters(of: data)) else {
                            return nil
                        }
                        return try LockedImageEnvelope.seal(try LockedImageEnvelope.opened(data, with: keys).contents, with: key)
                    }
                }
                return false
            } catch {
                return true
            }
        }
    }

    private static func files(in root: URL) -> [URL] {
        LinkFollower.listing(of: root, skipping: AssetAwareMover.unwalkedFolders).files.compactMap { place in
            let url = root.appendingPathComponent(place.joined(separator: "/"))
            var info = stat()
            // Reading an evicted one would download it.
            guard stat(url.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                return nil
            }
            return url
        }
    }
}
