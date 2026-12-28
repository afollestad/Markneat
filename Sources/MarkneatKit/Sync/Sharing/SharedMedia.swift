import Foundation
import UniformTypeIdentifiers

/// The media a shared note shows, of which those from its folder or below can join its share
/// (`WorkspaceSync.queueShareMembership`): a participant's copy of the note can't reach above its folder.
struct SharedMedia: Sendable {
    struct Note: Equatable, Sendable {
        let id: SyncRecordID
        /// Relative to the workspace's folder.
        let path: String
        let digest: String

        /// Whether the note's links lead where `other`'s do, whatever its name.
        func links(alike other: Note) -> Bool {
            digest == other.digest && (path as NSString).deletingLastPathComponent == (other.path as NSString).deletingLastPathComponent
        }
    }

    /// A local file the note's text names, media or not, as a file that isn't can become so by a rename.
    struct Link: Hashable, Sendable {
        /// The path as written (`name(of:)`), which stays as the note moves: where it leads can change with that.
        let name: String
        /// Relative to the workspace's folder; `nil` for a file outside it.
        let path: String?
        /// Whether the file is in the note's folder or below.
        let isInReach: Bool
        /// Whether the note shows the file, rather than only link to it, or hold what would show it in code.
        let isShown: Bool
    }

    /// The note as it was read, so it's read again only once it changes or moves, which moves what its links reach.
    let read: Note
    /// The digest of its text (`MarkdownFileStore.digest(ofText:)`).
    let text: Data
    /// What the note's key is made with; `nil` for one that isn't locked.
    let lock: NoteKeyParameters?
    let links: Set<Link>
    /// Where `links` came from, once told apart (`WorkspaceSync.readLinks`), as kept: so a compare needn't open that.
    var origins: SharedLinks?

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
            read[note.id] = SharedMedia(
                read: note,
                text: MarkdownFileStore.digest(ofText: file.source.bytes),
                lock: file.form.key?.parameters,
                links: links(in: file.source, at: note.path, in: root)
            )
        }
        return read
    }

    static func links(in source: SourceBuffer, at path: String, in root: URL) -> Set<Link> {
        // Only a path that exists loses its `/private` here, which iOS storage has, so a missing file is spelled from this.
        let root = root.standardizedFileURL
        let workspace = root.path + "/"
        let folder = root.appendingPathComponent((path as NSString).deletingLastPathComponent, isDirectory: true)
        let below = folder.standardizedFileURL.path + "/"
        let shown = MarkdownReferences.shownSources(in: MarkdownParser.parse(source))
        let text = String(utf8: source.bytes)
        let named = MarkdownReferences.candidates(in: text).map(\.destination)
        let inCode = unwrapped(text).map { MarkdownReferences.shownSources(in: MarkdownParser.parse(SourceBuffer($0))) } ?? []
        var links: Set<Link> = []
        for destination in shown.union(named).union(inCode) {
            guard let name = name(of: destination), let file = AssetAwareMover.localFile(destination, in: folder) else {
                continue
            }
            links.insert(Link(
                name: name,
                path: file.path.hasPrefix(workspace) ? String(file.path.dropFirst(workspace.count)) : nil,
                isInReach: file.path.hasPrefix(below),
                isShown: shown.contains(destination)
            ))
        }
        return links
    }

    /// `text` without what makes code of any of it; `nil` when nothing does.
    private static func unwrapped(_ text: String) -> String? {
        guard text.range(of: "`|~{3}|(?m:^( {4}| {0,3}\t))", options: .regularExpression) != nil else {
            return nil
        }
        return text.replacingOccurrences(of: "`|~{3,}|(?m:^[ \t]+)", with: "", options: .regularExpression)
    }

    /// The files `version`, a note's bytes, names, and the key that opened it; `nil` when it can't be read, as a locked one
    /// `keys` can't open, or is too large to read on the main actor.
    static func links(in version: Data, at path: String, in root: URL, keys: NoteKeyring?) -> (links: Set<Link>, key: NoteKey?)? {
        guard version.count <= SyncFileReader.mergeLimit, let (contents, key) = try? MarkdownFileStore.opened(version, with: keys),
              let text = try? TextDecoder.decode(contents).utf8 else {
            return nil
        }
        return (links(in: SourceBuffer(bytes: text), at: path, in: root), key)
    }

    /// Whether a link's `name` is of a kind of file notes show, by its extension.
    static func isMedia(_ name: String) -> Bool {
        UTType(filenameExtension: (name as NSString).pathExtension).map(AssetAwareMover.isShown) == true
    }

    /// The path `destination` holds, however it's escaped; `nil` for one to no file beside the note.
    static func name(of destination: String) -> String? {
        AssetAwareMover.localPath(destination).map(key)
    }
}
