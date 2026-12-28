import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Moves or copies a file or folder into another folder, of the same workspace or another, so the Markdown files that
/// go keep pointing at what they pointed at before (`MarkdownReferences`).
///
/// - A Markdown file carries the images (and videos, audio, PDFs) it shows from its own folder or below to the same
///   place beside its new location (`TransferPlan.add`). A move takes along those nothing else in the workspace may
///   use (`unshared`); the others are copied, their originals left for what else shows them.
/// - A folder carries everything in it, so references between its files hold as they are.
/// - Other references are rewritten to reach the same file from the new location. Into another workspace, an image from
///   outside what moved is copied into an `assets` folder beside the file instead, and a link to another file is left as
///   written, since the workspace it pointed into stays behind.
///
/// Files elsewhere that point at what moved aren't changed. Every step is coordinated (`CoordinatedFiles`), so open
/// sessions follow; it blocks while it reads and copies, so call it off the main actor.
public enum AssetAwareMover {
    public enum Mode: Sendable, Equatable {
        case move
        case copy
    }

    public struct Request: Sendable {
        public var item: URL
        public var folder: URL
        public var mode: Mode
        /// Whether `folder` is in another workspace than `item`.
        public var crossesWorkspaces: Bool
        /// Where each rewrite is expected before it's written, so an open note merges it into unsaved edits.
        public var rewrites: RewriteExpectations?
        /// The workspace's folder: for the moved notes' wiki links that name what moved by its old place, and for which of
        /// a moving note's images nothing else uses (`unshared`), which go with it.
        public var root: URL?
        /// The notes whose edits aren't on disk, wherever they are: while one in the workspace, however it's reached, may
        /// show any image, a moving note takes none along.
        public var unsavedNotes: [URL]
        /// Counts the transfer's work in bytes (its notes read, the item copied, its notes rewritten), and stops it,
        /// throwing `CancellationError` with nothing changed, once it's cancelled before the item goes; then it's
        /// committed (`CopyProgress.commit()`), as a move whose notes were left half rewritten would break their links.
        public var progress: CopyProgress?
        /// Where items moved before this one, together with it (one drop of several), went, by where they were: a
        /// reference to one, or to something inside one, that's gone from where it was written leads where it went, as
        /// one written to the note's own images would (`landing(of:among:)`).
        public var earlier: [URL: URL]
        /// The notes that go as they are, never rewritten, by their paths lowercased.
        public var keeping: Set<String>
        /// The images the notes going show that are copied beside where they land wherever they are, by their paths
        /// lowercased.
        public var copyingOut: Set<String>
        /// Names no image may land under, though nothing is there (`WorkspaceSync.linkedNames(around:besides:)`).
        public var reserved: LinkedNames?

        public init(
            item: URL,
            folder: URL,
            mode: Mode,
            crossesWorkspaces: Bool,
            rewrites: RewriteExpectations? = nil,
            root: URL? = nil,
            unsavedNotes: [URL] = [],
            progress: CopyProgress? = nil,
            earlier: [URL: URL] = [:],
            keeping: Set<String> = [],
            copyingOut: Set<String> = []
        ) {
            self.item = item
            self.folder = folder
            self.mode = mode
            self.crossesWorkspaces = crossesWorkspaces
            self.rewrites = rewrites
            self.root = root
            self.unsavedNotes = unsavedNotes
            self.progress = progress
            self.earlier = earlier
            self.keeping = keeping
            self.copyingOut = copyingOut
        }
    }

    public struct Outcome: Sendable, Equatable {
        /// Where the item landed.
        public let destination: URL
        /// Markdown files, where they landed, with a reference that couldn't be rewritten: one the re-parse check
        /// refused, or in a file that couldn't be read for it (`TravellingDocument.read`).
        public let unrewritten: [URL]
        /// What undoing the transfer needs (`undo(_:trash:)`); `nil` when nothing moved.
        public let undo: Undo?
    }

    /// Larger Markdown files travel as they are: reading one back twice to check a rewrite would take too long.
    static let maxRewrittenFileSize = 50_000_000

    public static func transfer(_ request: Request) throws -> Outcome {
        let item = request.item.standardizedFileURL
        let folder = request.folder.standardizedFileURL
        // A folder deleted (or a workspace renamed) since the transfer was asked for is never made again: whatever
        // landed there would be outside every workspace.
        var isDirectory: ObjCBool = false
        // Past a symbolic link, as a folder linked into the workspace takes drops like any.
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: folder, NSFilePathErrorKey: folder.path])
        }
        if request.mode == .move, item.deletingLastPathComponent().canonicalFilePath == folder.canonicalFilePath {
            return Outcome(destination: request.item, unrewritten: [], undo: nil)
        }
        let destination = try FileOperations.destination(for: item, in: folder)
        let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let isFolder = values?.isDirectory == true
        let travelling = travellingNotes(of: item, to: destination, isFolder: isFolder, isLink: values?.isSymbolicLink == true)
            .filter { !request.keeping.contains($0.origin.standardizedFileURL.path.lowercased()) }
        let progress = request.progress ?? CopyProgress()
        let sizes = travelling.map { TravellingDocument.rewrittenSize(of: $0.origin) }
        progress.expect(Int64(2 * sizes.reduce(0, +) + bytesCopied(by: request, of: item, isLink: values?.isSymbolicLink == true, progress)))
        var plan = TransferPlan(item: item, destination: destination, isFolder: isFolder, request: request, progress: progress)
        let (documents, unread) = try read(travelling, sizes: sizes, into: &plan, progress: progress)
        let linkTarget = values?.isSymbolicLink == true ? try? FileManager.default.destinationOfSymbolicLink(atPath: item.path) : nil
        try plan.copyImagesAndTransferItem()
        if let linkTarget {
            reaim(destination, whichLedTo: linkTarget, from: item.deletingLastPathComponent())
        }
        var unrewritten = unread
        for (document, size) in documents {
            if !plan.rewrite(document) {
                unrewritten.append(document.landing)
            }
            progress.advance(by: Int64(size))
        }
        return Outcome(destination: destination, unrewritten: unrewritten, undo: plan.undo(linkTarget: linkTarget, unread: unread))
    }

    /// The Markdown files that go, each from where it is to where it lands. A symbolic link goes as the link it is:
    /// rewriting the note through it would change the note it leads to, which stays where it was.
    private static func travellingNotes(of item: URL, to destination: URL, isFolder: Bool, isLink: Bool) -> [(origin: URL, landing: URL)] {
        if isLink {
            return []
        }
        if isFolder {
            return markdownFiles(in: item).map { (item.appendingPathComponent($0), destination.appendingPathComponent($0)) }
        }
        return MarkdownFileTypes.isMarkdown(item) ? [(item, destination)] : []
    }

    /// Reads each of `travelling` into `plan`; returns the notes read, each with its size as counted, and where those it
    /// couldn't read land. Each is planned from its contents, then let go: a folder of large notes mustn't be held in
    /// memory at once; its rewrite reads it again (`TravellingDocument.digest`).
    private static func read(
        _ travelling: [(origin: URL, landing: URL)],
        sizes: [Int],
        into plan: inout TransferPlan,
        progress: CopyProgress
    ) throws -> (documents: [(TravellingDocument, Int)], unread: [URL]) {
        var documents: [(TravellingDocument, Int)] = []
        var unread: [URL] = []
        for ((origin, landing), size) in zip(travelling, sizes) {
            guard !progress.isCancelled else {
                throw CancellationError()
            }
            guard let (document, contents) = TravellingDocument.read(origin, landing: landing, keys: plan.request.rewrites?.keys) else {
                unread.append(landing)
                // Its rewrite's share too, as it has none.
                progress.advance(by: Int64(2 * size))
                continue
            }
            plan.add(document, reading: contents)
            documents.append((document, size))
            progress.advance(by: Int64(size))
        }
        return (documents, unread)
    }

    /// The bytes transferring `item` copies, as far as a look now tells: none for a move that's a rename, or of a
    /// symbolic link, which goes as itself.
    private static func bytesCopied(by request: Request, of item: URL, isLink: Bool, _ progress: CopyProgress) -> Int {
        guard !isLink, request.mode == .copy || !CoordinatedFiles.sharesVolume(item, request.folder) else {
            return 0
        }
        let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        guard values?.isDirectory == true else {
            return values?.fileSize ?? 0
        }
        return (try? FolderCopier.scan(item, contents: .everything) { progress.isCancelled })?.byteCount ?? 0
    }

    /// Points `link`, a symbolic link that moved or was copied, at what it led to from `folder`, where it was: a
    /// relative target leads somewhere else, or nowhere, from its new place. One that can't be pointed there stays as it
    /// was (`retarget`).
    static func reaim(_ link: URL, whichLedTo target: String, from folder: URL) {
        guard !target.hasPrefix("/") else {
            return
        }
        let resolved = URL(fileURLWithPath: folder.appendingPathComponent(target).standardizedFileURL.path)
        retarget(link, to: relativePath(of: resolved, from: link.deletingLastPathComponent()))
    }

    /// Points the symbolic link `link` at `target`, the new link taking the old one's place in one step, so it never
    /// goes missing; returns whether it leads there. Anything but a link stays as it is, never replaced by one.
    @discardableResult
    static func retarget(_ link: URL, to target: String) -> Bool {
        guard let current = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else {
            return false
        }
        guard current != target else {
            return true
        }
        let temporary = link.deletingLastPathComponent().appendingPathComponent(".markneat-link-\(UUID().uuidString)")
        guard (try? FileManager.default.createSymbolicLink(atPath: temporary.path, withDestinationPath: target)) != nil else {
            return false
        }
        if rename(temporary.path, link.path) != 0 {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        return true
    }

    /// Folders a moved folder's walk (`markdownFiles`) and the scan for an image's other users (`unshared`) never enter:
    /// tools' files, thousands of them, and no notes of the person's.
    static let unwalkedFolders: Set<String> = [".git", "node_modules"]

    /// The Markdown files in `folder` and below, as paths from `folder`: hidden ones too, which go along with the folder
    /// and must keep their links as much as any, but none inside a package or `unwalkedFolders`.
    static func markdownFiles(in folder: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }
        let base = URL(fileURLWithPath: folder.canonicalFilePath)
        var files: [String] = []
        for case let url as URL in enumerator {
            if unwalkedFolders.contains(url.lastPathComponent) {
                enumerator.skipInsides(of: url)
            } else if MarkdownFileTypes.isMarkdown(url), (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                files.append(relativePath(of: URL(fileURLWithPath: url.canonicalFilePath), from: base))
            }
        }
        return files
    }

    // MARK: - Paths

    /// A destination as a path, apart from its `?query` or `#fragment`, which name no part of the file. By scalar: an
    /// anchor may start with an emoji's leftover U+FE0F, which joins the `#`.
    static func splitPath(_ destination: String) -> (path: String, suffix: String) {
        guard let end = destination.unicodeScalars.firstIndex(where: { $0 == "?" || $0 == "#" }) else {
            return (destination, "")
        }
        return (String(destination[..<end]), String(destination[end...]))
    }

    /// The file a destination names relative to `directory`: `nil` for a web address or any other scheme, an absolute
    /// path (which still holds wherever the file goes), or an anchor in the same file.
    static func localFile(_ destination: String, in directory: URL) -> URL? {
        localPath(destination).map { URL(fileURLWithPath: directory.appendingPathComponent($0).standardizedFileURL.path) }
    }

    /// The relative path a destination holds, decoded; `nil` where `localFile(_:in:)` is.
    static func localPath(_ destination: String) -> String? {
        let path = splitPath(destination.trimmingCharacters(in: .whitespaces)).path
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !hasScheme(path) else {
            return nil
        }
        return path.removingPercentEncoding ?? path
    }

    /// Where `file` went with one of `earlier`'s items, by where each was: the item itself, or what's inside it.
    static func landing(of file: URL, among earlier: [URL: URL]) -> URL? {
        let path = file.standardizedFileURL.path
        for (origin, landing) in earlier {
            let item = origin.standardizedFileURL.path
            if path == item {
                return landing
            }
            if path.hasPrefix(item + "/") {
                return landing.appendingPathComponent(String(path.dropFirst(item.count + 1)))
            }
        }
        return nil
    }

    /// `file`'s path from `directory`, climbing with `..` where it must.
    static func relativePath(of file: URL, from directory: URL) -> String {
        let fileComponents = file.standardizedFileURL.pathComponents
        let directoryComponents = directory.standardizedFileURL.pathComponents
        var shared = 0
        while shared < min(fileComponents.count, directoryComponents.count), fileComponents[shared] == directoryComponents[shared] {
            shared += 1
        }
        let climbs = Array(repeating: "..", count: directoryComponents.count - shared)
        let path = (climbs + fileComponents[shared...]).joined(separator: "/")
        return path.isEmpty ? "." : path
    }

    /// A path as a destination writes it: anything a destination would read as an escape, a query, a fragment, a scheme, an
    /// end, or a quote, and any whitespace (a screenshot's name has U+202F), percent-encoded as UTF-8. Other characters,
    /// letters beyond ASCII among them, stay as they are, but composed (`composed(_:)`).
    static func encoded(_ path: String) -> String {
        var result = ""
        for scalar in composed(path).unicodeScalars {
            let isSyntax = scalar.isASCII && (scalar.value < 0x21 || scalar.value == 0x7F || "%#?:()<>\\\"'`[]".unicodeScalars.contains(scalar))
            if isSyntax || scalar.properties.isWhitespace {
                result += MarkdownReferences.percentEncoded(scalar)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// `path` with its accents composed: a file URL spells `ü` as two characters, which Git and Linux take for another name.
    /// Not the blocks file URLs leave alone, whose characters composing turns into others for good (U+FA19 into U+795E).
    static func composed(_ path: String) -> String {
        var result = ""
        // A character at a time: composing takes the square of the length, and a note may name a path as long as itself.
        for character in path {
            var run = String.UnicodeScalarView()
            for scalar in character.unicodeScalars {
                switch scalar.value {
                case 0x2000...0x2FFF, 0xF900...0xFAFF, 0x2F800...0x2FAFF:
                    result += String(run).precomposedStringWithCanonicalMapping
                    result.unicodeScalars.append(scalar)
                    run = String.UnicodeScalarView()
                default:
                    run.append(scalar)
                }
            }
            result += String(run).precomposedStringWithCanonicalMapping
        }
        return result
    }

    /// Whether `url` is a file a note shows that may go along with it: past any symlinks, an ordinary file of a shown
    /// type, no larger than `ImageReads.maxFileBytes`. Anything else a note names that way (a key, a database) stays,
    /// as export leaves it (`HTMLExporter.isCopyableImage`).
    static func isCopyableShownFile(_ url: URL) -> Bool {
        shownSize(of: url).map { $0 <= ImageReads.maxFileBytes } ?? false
    }

    /// The size of `url`, past any symlinks, or `nil` when it isn't an ordinary file of a shown type.
    static func shownSize(of url: URL) -> Int? {
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey]),
              values.isRegularFile == true, let type = values.contentType, isShown(type) else {
            return nil
        }
        return values.fileSize ?? .max
    }

    /// Whether a note shows files of `type` in place.
    static func isShown(_ type: UTType) -> Bool {
        [.image, .audiovisualContent, .pdf].contains { type.conforms(to: $0) }
    }

    static func isInside(_ file: URL, _ folder: URL) -> Bool {
        file.path.hasPrefix(folder.path.hasSuffix("/") ? folder.path : folder.path + "/")
    }

    /// Whether `file` is inside `folder` past every symbolic link, so a folder linked in from elsewhere doesn't count.
    static func isReallyInside(_ file: URL, _ folder: URL) -> Bool {
        isInside(URL(fileURLWithPath: file.canonicalFilePath), URL(fileURLWithPath: folder.canonicalFilePath))
    }

    /// Whether `path` starts with a URL scheme (`https:`, `mailto:`); a colon after a slash names a file.
    private static func hasScheme(_ path: String) -> Bool {
        guard let colon = path.firstIndex(of: ":") else {
            return false
        }
        let scheme = path[..<colon]
        return !scheme.isEmpty && !scheme.contains("/") && scheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }
    }
}

/// A Markdown file that moves or is copied, as read before it goes.
struct TravellingDocument {
    /// What a note held as read, which its planning needs and nothing keeps after.
    struct Contents {
        let bytes: [UInt8]
        let parsed: MarkdownDocument
        /// What a locked note is sealed with.
        var key: NoteKey?
    }

    let origin: URL
    let landing: URL
    /// What the note held as read, so its rewrite never writes over a change made since.
    let digest: SHA256.Digest
    /// The destinations of the files it shows, as read (`MarkdownReferences.shownSources`).
    let shownSources: Set<String>

    /// `nil` for a file that can't be rewritten: too large, unreadable, or not text Markneat can write back unchanged,
    /// as a locked note `keys` can't open.
    static func read(_ origin: URL, landing: URL, keys: NoteKeyring?) -> (TravellingDocument, Contents)? {
        guard let size = (try? origin.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= AssetAwareMover.maxRewrittenFileSize,
              let file = try? MarkdownFileStore.read(origin, keys: keys), file.readOnlyReason != .undecodable else {
            return nil
        }
        let parsed = MarkdownParser.parse(file.source)
        let document = TravellingDocument(
            origin: origin,
            landing: landing,
            digest: SHA256.hash(data: file.source.bytes),
            shownSources: MarkdownReferences.shownSources(in: parsed)
        )
        return (document, Contents(bytes: file.source.bytes, parsed: parsed, key: file.form.key))
    }

    /// The bytes a transfer reads, and then rewrites, of the note at `url`, as its progress counts them: none of one too
    /// large to rewrite (`AssetAwareMover.maxRewrittenFileSize`), which only travels.
    static func rewrittenSize(of url: URL) -> Int {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return size <= AssetAwareMover.maxRewrittenFileSize ? size : 0
    }

    var originDirectory: URL {
        origin.deletingLastPathComponent()
    }

    var landingDirectory: URL {
        landing.deletingLastPathComponent()
    }
}

extension FileManager.DirectoryEnumerator {
    /// Passes over what's in `url`, just listed. For a file, as the `.git` one of a submodule, `skipDescendants()` passes over
    /// what's in the folder listed next.
    func skipInsides(of url: URL) {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            skipDescendants()
        }
    }
}
