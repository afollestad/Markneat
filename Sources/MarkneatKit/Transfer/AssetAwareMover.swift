import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Moves or copies a file or folder into another folder, of the same workspace or another, so the Markdown files that
/// go keep pointing at what they pointed at before (`MarkdownReferences`).
///
/// - A Markdown file carries the images (and videos, audio, PDFs) it shows from its own folder or below
///   (`assets/photo.png`) to the same place beside its new location. A move takes along those nothing else in the
///   workspace may use, judged by where links lead and, where none does, by name, as no scan can be sure what an
///   Obsidian `![[photo.png]]` finds (`unshared`); the others are copied, their originals left for what else shows them.
///   A note at the workspace's root, whose folder holds every image there, carries only the ones it takes along.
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
        /// The notes whose edits aren't on disk (in conflict, whose file went, or a save didn't reach), wherever they are:
        /// while one in the workspace, however it's reached (a folder linked in), may show any image, a moving note takes
        /// none along.
        public var unsavedNotes: [URL]
        public init(
            item: URL,
            folder: URL,
            mode: Mode,
            crossesWorkspaces: Bool,
            rewrites: RewriteExpectations? = nil,
            root: URL? = nil,
            unsavedNotes: [URL] = []
        ) {
            self.item = item
            self.folder = folder
            self.mode = mode
            self.crossesWorkspaces = crossesWorkspaces
            self.rewrites = rewrites
            self.root = root
            self.unsavedNotes = unsavedNotes
        }
    }

    public struct Outcome: Sendable, Equatable {
        /// Where the item landed.
        public let destination: URL
        /// Markdown files, where they landed, with a reference that couldn't be rewritten: one the re-parse check
        /// refused, or in a file too large, or not text, to read and write back as it was.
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
        // A symbolic link goes as the link it is: rewriting the note through it would change the note it leads to,
        // which stays where it was.
        let travelling: [(origin: URL, landing: URL)] = if values?.isSymbolicLink == true {
            []
        } else if isFolder {
            markdownFiles(in: item).map { (item.appendingPathComponent($0), destination.appendingPathComponent($0)) }
        } else if MarkdownFileTypes.isMarkdown(item) {
            [(item, destination)]
        } else {
            []
        }
        // Each note is planned from its contents, then let go: a folder of large notes mustn't be held in memory at once.
        // Its rewrite reads it again, and only writes over what was planned from (`TravellingDocument.digest`).
        var plan = TransferPlan(item: item, destination: destination, isFolder: isFolder, request: request)
        var documents: [TravellingDocument] = []
        var unread: [URL] = []
        for (origin, landing) in travelling {
            guard let (document, contents) = TravellingDocument.read(origin, landing: landing) else {
                unread.append(landing)
                continue
            }
            plan.add(document, reading: contents)
            documents.append(document)
        }
        let linkTarget = values?.isSymbolicLink == true ? try? FileManager.default.destinationOfSymbolicLink(atPath: item.path) : nil
        try plan.copyImagesAndTransferItem()
        if let linkTarget {
            reaim(destination, whichLedTo: linkTarget, from: item.deletingLastPathComponent())
        }
        let unrewritten = unread + documents.filter { !plan.rewrite($0) }.map(\.landing)
        return Outcome(destination: destination, unrewritten: unrewritten, undo: plan.undo(linkTarget: linkTarget))
    }

    /// Points `link`, a symbolic link that moved or was copied, at what it led to from `folder`, where it was: a
    /// relative target (`Real.md`) leads somewhere else, or nowhere, from its new place. The new link takes the old
    /// one's place in one step, so it never goes missing; one that can't stays as it was.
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

    /// The Markdown files in `folder` and below, as paths from `folder`: hidden ones too (`.drafts/x.md`), which go
    /// along with the folder and must keep their links as much as any, but none inside a package or `unwalkedFolders`.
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
                enumerator.skipDescendants()
            } else if MarkdownFileTypes.isMarkdown(url), (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                files.append(relativePath(of: URL(fileURLWithPath: url.canonicalFilePath), from: base))
            }
        }
        return files
    }

    // MARK: - Paths

    /// A destination as a path, apart from its `?query` or `#fragment`, which name no part of the file.
    static func splitPath(_ destination: String) -> (path: String, suffix: String) {
        guard let end = destination.firstIndex(where: { $0 == "?" || $0 == "#" }) else {
            return (destination, "")
        }
        return (String(destination[..<end]), String(destination[end...]))
    }

    /// The file a destination names relative to `directory`: `nil` for a web address or any other scheme, an absolute
    /// path (which still holds wherever the file goes), or an anchor in the same file.
    static func localFile(_ destination: String, in directory: URL) -> URL? {
        let path = splitPath(destination.trimmingCharacters(in: .whitespaces)).path
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !hasScheme(path) else {
            return nil
        }
        return URL(fileURLWithPath: directory.appendingPathComponent(path.removingPercentEncoding ?? path).standardizedFileURL.path)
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

    /// A path as a destination writes it: anything a destination would read as an escape, a query, a fragment, an end,
    /// or a quote, and any whitespace (a screenshot's name has U+202F), percent-encoded as UTF-8. Other characters,
    /// letters beyond ASCII among them, stay as they are.
    static func encoded(_ path: String) -> String {
        var result = ""
        for scalar in path.unicodeScalars {
            let isSyntax = scalar.isASCII && (scalar.value < 0x21 || scalar.value == 0x7F || "%#?()<>\\\"'`[]".unicodeScalars.contains(scalar))
            if isSyntax || scalar.properties.isWhitespace {
                result += MarkdownReferences.percentEncoded(scalar)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Whether `url` is a file a note shows that may go along with it: past any symlinks, an ordinary file of an image,
    /// video, audio, or PDF type, no larger than `HTMLExporter.maxImageBytes`. Anything else a note names that way (a
    /// key, a database) stays, as export leaves it (`HTMLExporter.isCopyableImage`).
    static func isCopyableShownFile(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath()
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentTypeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) <= HTMLExporter.maxImageBytes, let type = values.contentType else {
            return false
        }
        return [UTType.image, .audiovisualContent, .pdf].contains { type.conforms(to: $0) }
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
    }

    let origin: URL
    let landing: URL
    /// What the note held as read, so its rewrite never writes over a change made since.
    let digest: SHA256.Digest
    /// The destinations of the files it shows, as read (`MarkdownReferences.shownSources`).
    let shownSources: Set<String>

    /// `nil` for a file that can't be rewritten: too large, unreadable, or not text Markneat can write back unchanged.
    static func read(_ origin: URL, landing: URL) -> (TravellingDocument, Contents)? {
        guard let size = (try? origin.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= AssetAwareMover.maxRewrittenFileSize,
              let file = try? MarkdownFileStore.read(origin), file.readOnlyReason != .undecodable else {
            return nil
        }
        let parsed = MarkdownParser.parse(file.source)
        let document = TravellingDocument(
            origin: origin,
            landing: landing,
            digest: SHA256.hash(data: file.source.bytes),
            shownSources: MarkdownReferences.shownSources(in: parsed)
        )
        return (document, Contents(bytes: file.source.bytes, parsed: parsed))
    }

    var originDirectory: URL {
        origin.deletingLastPathComponent()
    }

    var landingDirectory: URL {
        landing.deletingLastPathComponent()
    }
}
