import Foundation

/// Brings a dropped, pasted, or chosen image into reach of the document it goes into, and says what to write as its
/// source. A file already in the document's folder (or under it) is pointed at where it is; anything else is copied into
/// an `assets` folder beside the document, under a name a Markdown destination holds without escaping.
public enum AssetImporter {
    public static let folderName = "assets"

    /// The source to write for `file`, an image dropped or chosen for a document in `documentDirectory`.
    public static func importFile(_ file: URL, into documentDirectory: URL) throws -> String {
        if let path = relativePath(of: file, from: documentDirectory) {
            return path
        }
        let stem = sanitizedStem(file.deletingPathExtension().lastPathComponent)
        let destination = try uniqueDestination(stem: stem, pathExtension: file.pathExtension.lowercased(), in: documentDirectory)
        try CoordinatedFiles.copy(file, to: destination)
        return "\(folderName)/\(destination.lastPathComponent)"
    }

    /// The source to write for image `data` (a pasted screenshot), saved as `name.pathExtension` in the document's
    /// `assets` folder.
    public static func importData(_ data: Data, named name: String, pathExtension: String, into documentDirectory: URL) throws -> String {
        let destination = try uniqueDestination(stem: sanitizedStem(name), pathExtension: pathExtension.lowercased(), in: documentDirectory)
        try CoordinatedFiles.write(data, to: destination)
        return "\(folderName)/\(destination.lastPathComponent)"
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
    static func relativePath(of file: URL, from directory: URL) -> String? {
        let fileComponents = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let directoryComponents = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard fileComponents.count > directoryComponents.count, Array(fileComponents.prefix(directoryComponents.count)) == directoryComponents else {
            return nil
        }
        let path = fileComponents.dropFirst(directoryComponents.count).joined(separator: "/")
        return path.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "#", with: "%23").replacingOccurrences(of: "?", with: "%3F")
    }

    private static func uniqueDestination(stem: String, pathExtension: String, in documentDirectory: URL) throws -> URL {
        let folder = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `FileNames.unique` adds " 2", which would need escaping: a dash keeps the name plain.
        var candidate = folder.appendingPathComponent("\(stem).\(pathExtension)")
        var counter = 2
        while FileNames.isTaken(candidate, excluding: nil) {
            candidate = folder.appendingPathComponent("\(stem)-\(counter).\(pathExtension)")
            counter += 1
        }
        return candidate
    }
}
