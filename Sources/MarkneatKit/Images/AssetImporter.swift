import Foundation

/// Brings a dropped, pasted, or chosen image into reach of the document it goes into, and says what to write as its
/// source. A file already in the document's folder (or under it) is pointed at where it is; anything else is copied into
/// an `assets` folder beside the document, under a name a Markdown destination holds without escaping.
public enum AssetImporter {
    public static let folderName = "assets"

    /// An image brought beside a document: the source to write, and the copy made for it, if one was, which
    /// `discard(_:)` takes back when the image doesn't go in after all.
    public struct Imported: Equatable, Sendable {
        public let source: String
        let copy: URL?
        /// Whether the `assets` folder was made for the copy.
        let madeFolder: Bool
    }

    /// The source to write for `file`, an image dropped or chosen for a document in `documentDirectory`. A symlink is
    /// copied as the file it points at: a link's relative target would point nowhere from `assets`. Blocks while it
    /// copies, which for a large file, or one a cloud provider has to download first, can take long: `progress` counts
    /// its bytes (`byteCount(of:into:)`) and stops it.
    public static func importFile(_ file: URL, into documentDirectory: URL, progress: CopyProgress? = nil) throws -> Imported {
        if let path = relativePath(of: file, from: documentDirectory) {
            return Imported(source: path, copy: nil, madeFolder: false)
        }
        return try copyFile(file, into: documentDirectory, progress: progress)
    }

    /// `importFile`'s copy, made even of a file already under `documentDirectory`.
    static func copyFile(_ file: URL, into documentDirectory: URL, progress: CopyProgress? = nil) throws -> Imported {
        let original = file.resolvingSymlinksInPath()
        let stem = sanitizedStem(file.deletingPathExtension().lastPathComponent)
        // A link's own name may have no extension where the file it points at does.
        let pathExtension = (file.pathExtension.isEmpty ? original.pathExtension : file.pathExtension).lowercased()
        let (destination, madeFolder) = try uniqueDestination(stem: stem, pathExtension: pathExtension, in: documentDirectory)
        try making(destination, madeFolder: madeFolder) {
            try CoordinatedFiles.copy(original, to: destination, progress: progress)
        }
        progress?.advance(by: Int64((try? original.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        return Imported(source: "\(folderName)/\(destination.lastPathComponent)", copy: destination, madeFolder: madeFolder)
    }

    /// The bytes importing `file` into `documentDirectory` copies (`importFile`): none for a file already under it.
    /// A file a cloud provider has evicted still has its size.
    public static func byteCount(of file: URL, into documentDirectory: URL) -> Int64 {
        guard relativePath(of: file, from: documentDirectory) == nil,
              let size = try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return 0
        }
        return Int64(size)
    }

    /// The source to write for image `data` (a pasted screenshot), saved as `name.pathExtension` in the document's
    /// `assets` folder; `progress` counts its bytes once it's written.
    public static func importData(
        _ data: Data, named name: String, pathExtension: String, into documentDirectory: URL, progress: CopyProgress? = nil
    ) throws -> Imported {
        let (destination, madeFolder) = try uniqueDestination(
            stem: sanitizedStem(name), pathExtension: pathExtension.lowercased(), in: documentDirectory
        )
        try making(destination, madeFolder: madeFolder) {
            try CoordinatedFiles.write(data, to: destination)
        }
        progress?.advance(by: Int64(data.count))
        return Imported(source: "\(folderName)/\(destination.lastPathComponent)", copy: destination, madeFolder: madeFolder)
    }

    /// Deletes the copies `images` made, and an `assets` folder made for them that they leave empty: images that
    /// didn't go into the document (one later in the batch failed, or the edit was refused), which nothing points at.
    public static func discard(_ images: [Imported]) {
        for copy in images.compactMap(\.copy) {
            try? CoordinatedFiles.delete(copy) { try FileManager.default.removeItem(at: $0) }
        }
        Set(images.filter(\.madeFolder).compactMap { $0.copy?.deletingLastPathComponent() }).forEach(removeIfEmpty)
    }

    /// Runs `make`, which makes `destination`; if it fails, the `assets` folder made for it goes too, when empty.
    private static func making(_ destination: URL, madeFolder: Bool, _ make: () throws -> Void) throws {
        do {
            try make()
        } catch {
            if madeFolder {
                removeIfEmpty(destination.deletingLastPathComponent())
            }
            throw error
        }
    }

    /// Deletes `folder` if nothing is in it, in one step (`rmdir`), so nothing put there meanwhile goes with it.
    private static func removeIfEmpty(_ folder: URL) {
        try? CoordinatedFiles.delete(folder) { target in
            guard rmdir(target.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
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
        let trimmed = String(stem.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        return trimmed.isEmpty ? "image" : trimmed
    }

    /// `file`'s path from `directory`, when it's inside it, with `%`, `#`, and `?` percent-encoded: unencoded, a source
    /// reads them as an escape, a fragment, and a query (`ImageReference`).
    public static func relativePath(of file: URL, from directory: URL) -> String? {
        let fileComponents = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let directoryComponents = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard fileComponents.count > directoryComponents.count, Array(fileComponents.prefix(directoryComponents.count)) == directoryComponents else {
            return nil
        }
        let path = fileComponents.dropFirst(directoryComponents.count).joined(separator: "/")
        return path.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "?", with: "%3F")
    }

    /// A name in the document's `assets` folder nothing has, and whether the folder had to be made for it.
    private static func uniqueDestination(stem: String, pathExtension: String, in documentDirectory: URL) throws -> (URL, madeFolder: Bool) {
        let folder = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        let madeFolder = !FileManager.default.fileExists(atPath: folder.path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `FileNames.unique` adds " 2", which would need escaping: a dash keeps the name plain.
        let suffix = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        var candidate = folder.appendingPathComponent(stem + suffix)
        var counter = 2
        while FileNames.isTaken(candidate, excluding: nil) {
            candidate = folder.appendingPathComponent("\(stem)-\(counter)\(suffix)")
            counter += 1
        }
        return (candidate, madeFolder)
    }
}
