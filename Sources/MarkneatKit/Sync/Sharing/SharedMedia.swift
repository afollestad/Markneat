import Foundation

/// The files a shared note shows from its folder or below, which join its share (`WorkspaceSync.queueShareMembership`):
/// a participant's copy of the note can't reach above its folder.
struct SharedMedia: Sendable {
    struct Note: Equatable, Sendable {
        let id: SyncRecordID
        /// Relative to the workspace's folder.
        let path: String
        let digest: String
    }

    /// The note as it was read, so it's read again only once it changes or moves, which moves what its links reach.
    let read: Note
    /// Relative to the workspace's folder, as `key` makes them.
    let paths: Set<String>

    /// `path` as the file system matches it, whatever its case; `String` equality already ignores Unicode normalization.
    static func key(_ path: String) -> String {
        path.lowercased()
    }

    /// Reads `notes` in the workspace folder `root`, off the main actor; one that can't be read, as a locked one `keys`
    /// can't open, is left out.
    @concurrent
    static func read(_ notes: [Note], in root: URL, keys: NoteKeyring?) async -> [SyncRecordID: SharedMedia] {
        var read: [SyncRecordID: SharedMedia] = [:]
        for note in notes {
            guard let file = try? MarkdownFileStore.read(root.appendingPathComponent(note.path), keys: keys) else {
                continue
            }
            read[note.id] = SharedMedia(read: note, paths: paths(shownBy: file.source, at: note.path, in: root))
        }
        return read
    }

    static func paths(shownBy source: SourceBuffer, at path: String, in root: URL) -> Set<String> {
        let workspace = root.standardizedFileURL.path + "/"
        let folder = root.appendingPathComponent((path as NSString).deletingLastPathComponent, isDirectory: true)
        let below = folder.standardizedFileURL.path + "/"
        var paths: Set<String> = []
        for destination in MarkdownReferences.shownSources(in: MarkdownParser.parse(source)) {
            guard let file = AssetAwareMover.localFile(destination, in: folder), file.path.hasPrefix(below) else {
                continue
            }
            paths.insert(key(String(file.path.dropFirst(workspace.count))))
        }
        return paths
    }
}
