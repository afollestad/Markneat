import Foundation

/// Brings a dropped, pasted, or chosen image into reach of the document it goes into, and says what to write as its
/// source. A file already in the document's folder (or under it) is pointed at where it is; anything else is copied into
/// an `assets` folder beside the document, under a name a Markdown destination holds without escaping. A note shared
/// with this account takes its copies into its share (`AssetClaim`), and a locked one's are sealed with its `key`, never
/// written plain beside it.
public enum AssetImporter {
    public static let folderName = "assets"

    /// An image brought beside a document: the source to write, and the copy made for it, if one was, which
    /// `discard(_:)` takes back when the image doesn't go in after all.
    public struct Imported: Equatable, Sendable {
        /// Composed (`AssetAwareMover.composed(_:)`).
        public let source: String
        let copy: URL?
        /// Whether the `assets` folder was made for the copy.
        let madeFolder: Bool
    }

    /// The source to write for `file`, an image dropped or chosen for a document in `documentDirectory`. A symlink is
    /// copied as the file it points at: a link's relative target would point nowhere from `assets`. Blocks while it
    /// copies, which for a large file, or one a cloud provider has to download first, can take long: `progress` counts
    /// its bytes (`byteCount(of:into:)`) and stops it.
    public static func importFile(
        _ file: URL, into documentDirectory: URL, claim: (any AssetClaim)? = nil, key: NoteKey? = nil, progress: CopyProgress? = nil
    ) throws -> Imported {
        if let path = pointedAt(file, from: documentDirectory, claim: claim) {
            return Imported(source: path, copy: nil, madeFolder: false)
        }
        return try copyFile(file, into: documentDirectory, claim: claim, key: key, progress: progress)
    }

    /// `importFile`'s copy, made even of a file already under `documentDirectory`.
    static func copyFile(
        _ file: URL, into documentDirectory: URL, claim: (any AssetClaim)? = nil, key: NoteKey? = nil, progress: CopyProgress? = nil
    ) throws -> Imported {
        let original = file.resolvingSymlinksInPath()
        let stem = sanitizedStem(file.deletingPathExtension().lastPathComponent)
        // A link's own name may have no extension where the file it points at does.
        let pathExtension = (file.pathExtension.isEmpty ? original.pathExtension : file.pathExtension).lowercased()
        let (destination, madeFolder) = try uniqueDestination(stem: stem, pathExtension: pathExtension, claim: claim, in: documentDirectory)
        try making(destination, madeFolder: madeFolder, claim: claim) {
            if let key, isLockable(original) {
                let contents = try CoordinatedFiles.read(original, progress: progress)
                try CoordinatedFiles.write(try sealed(contents, with: key), to: destination, creating: true)
            } else {
                try CoordinatedFiles.copy(original, to: destination, progress: progress)
            }
        }
        progress?.advance(by: Int64((try? original.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        return Imported(source: source(of: destination), copy: destination, madeFolder: madeFolder)
    }

    private static func source(of copy: URL) -> String {
        AssetAwareMover.composed("\(folderName)/\(copy.lastPathComponent)")
    }

    /// The bytes importing `file` into `documentDirectory` copies (`importFile`): none for a file already under it.
    /// A file a cloud provider has evicted still has its size.
    public static func byteCount(of file: URL, into documentDirectory: URL, claim: (any AssetClaim)? = nil) -> Int64 {
        guard pointedAt(file, from: documentDirectory, claim: claim) == nil,
              let size = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return 0
        }
        return Int64(size)
    }

    /// The source to write for image `data` (a pasted screenshot), saved as `name.pathExtension` in the document's
    /// `assets` folder; `progress` counts its bytes once it's written.
    public static func importData(
        _ data: Data, named name: String, pathExtension: String, into documentDirectory: URL, claim: (any AssetClaim)? = nil,
        key: NoteKey? = nil, progress: CopyProgress? = nil
    ) throws -> Imported {
        let (destination, madeFolder) = try uniqueDestination(
            stem: sanitizedStem(name), pathExtension: pathExtension.lowercased(), claim: claim, in: documentDirectory
        )
        try making(destination, madeFolder: madeFolder, claim: claim) {
            try CoordinatedFiles.write(try key.map { try sealed(data, with: $0) } ?? data, to: destination, creating: true)
        }
        progress?.advance(by: Int64(data.count))
        return Imported(source: source(of: destination), copy: destination, madeFolder: madeFolder)
    }

    /// Whether `file` is one a locked note seals: an image, as a PDF or a video it shows still opens in other apps.
    static func isLockable(_ file: URL) -> Bool {
        HTMLExporter.isCopyableImage(file)
    }

    /// `contents` sealed with `key`, or as they are when they're sealed already.
    static func sealed(_ contents: Data, with key: NoteKey) throws -> Data {
        LockedImageEnvelope.isLocked(contents) ? contents : try LockedImageEnvelope.seal(contents, with: key)
    }

    /// Deletes the copies `images` made, and an `assets` folder made for them that they leave empty: images that
    /// didn't go into the document (one later in the batch failed, or the edit was refused), which nothing points at.
    public static func discard(_ images: [Imported]) {
        for copy in images.compactMap(\.copy) {
            try? CoordinatedFiles.delete(copy) { try FileManager.default.removeItem(at: $0) }
        }
        Set(images.filter(\.madeFolder).compactMap { $0.copy?.deletingLastPathComponent() }).forEach(CoordinatedFiles.removeIfEmpty)
    }

    /// The source pointing at `file` where it is: under the document's folder, and in its share when it has one.
    public static func pointedAt(_ file: URL, from documentDirectory: URL, claim: (any AssetClaim)?) -> String? {
        relativePath(of: file, from: documentDirectory).flatMap { claim?.holds(file) == false ? nil : $0 }
    }

    /// Runs `make`, which makes `destination`, claimed for `claim` first; if it fails, the `assets` folder made for it
    /// goes too, when empty.
    private static func making(_ destination: URL, madeFolder: Bool, claim: (any AssetClaim)?, _ make: () throws -> Void) throws {
        claim?.claim(destination)
        defer { claim?.settle(destination) }
        do {
            try make()
        } catch {
            if madeFolder {
                CoordinatedFiles.removeIfEmpty(destination.deletingLastPathComponent())
            }
            throw error
        }
    }

    /// `name` with only letters, digits, `.`, `_`, and `-`: spaces and runs of anything else become one `-`, so the
    /// source needs no `<…>` or escapes. Never empty, and at most 80 characters.
    static func sanitizedStem(_ name: String) -> String {
        var stem = ""
        var pendingDash = false
        for character in name {
            if character.isLetter || character.isNumber || character == "." || character == "_" || character == "-" {
                if pendingDash, !stem.isEmpty {
                    stem.append("-")
                }
                pendingDash = false
                stem.append(character)
            } else {
                pendingDash = true
            }
        }
        let trimmed = FileNames.withoutLeadingMarks(String(stem.prefix(80))).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        return trimmed.isEmpty ? "image" : trimmed
    }

    /// `file`'s path from `directory`, when it's inside it, with `%`, `#`, `?`, and `:` percent-encoded: unencoded, a source
    /// reads them as an escape, a fragment, a query, and a URL's scheme (`ImageReference`).
    public static func relativePath(of file: URL, from directory: URL) -> String? {
        let fileComponents = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let directoryComponents = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard fileComponents.count > directoryComponents.count, Array(fileComponents.prefix(directoryComponents.count)) == directoryComponents else {
            return nil
        }
        let path = AssetAwareMover.composed(fileComponents.dropFirst(directoryComponents.count).joined(separator: "/"))
        // Literally: the `#` of an emoji such as `#️⃣` is one `Character` with its marks.
        return [("%", "%25"), ("#", "%23"), ("?", "%3F"), (":", "%3A")].reduce(path) { path, escape in
            path.replacingOccurrences(of: escape.0, with: escape.1, options: .literal)
        }
    }

    /// A name in the document's `assets` folder nothing has, and whether the folder had to be made for it.
    private static func uniqueDestination(
        stem: String, pathExtension: String, claim: (any AssetClaim)?, in documentDirectory: URL
    ) throws -> (URL, madeFolder: Bool) {
        let stem = claim?.nameSuffix().map { "\(stem)-\($0)" } ?? stem
        let folder = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        let madeFolder = !FileManager.default.fileExists(atPath: folder.path)
        try CoordinatedFiles.makeFolder(folder)
        // `FileNames.unique` adds " 2", which would need escaping: a dash keeps the name plain.
        let suffix = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        var candidate = folder.appendingPathComponent(stem + suffix)
        var counter = 2
        while FileNames.isTaken(candidate, excluding: nil) || claim?.reserves(candidate) == true {
            candidate = folder.appendingPathComponent("\(stem)-\(counter)\(suffix)")
            counter += 1
        }
        return (candidate, madeFolder)
    }
}

/// Has the copies `AssetImporter` makes go to the right people (`WorkspaceSync.assetClaim`): for a note shared with this
/// account, into its share, and so to its owner rather than into this account's own iCloud; for any other, into no share
/// whose note links the name. Called from whatever thread imports.
public protocol AssetClaim: Sendable {
    /// Whether `file`, under the note's folder, is in the share already, so the note may point at it where it is.
    func holds(_ file: URL) -> Bool
    /// What each copy's name ends with, so it lands on nothing its owner keeps beside the note that this Mac never sees.
    func nameSuffix() -> String?
    /// Whether no copy may go at `file`, though nothing is there.
    func reserves(_ file: URL) -> Bool
    /// Claims `file`, named but not yet written, so sync never takes it for this account's own.
    func claim(_ file: URL)
    /// `file`'s write ended, written or not.
    func settle(_ file: URL)
}
