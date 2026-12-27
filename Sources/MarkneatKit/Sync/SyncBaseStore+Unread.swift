import Foundation

extension SyncBaseStore {
    /// Whether any of what sync keeps in `directory`, for whichever account, its own or shared with it, is there but can't
    /// be read yet (`StoredJSON.read()`): opened then, a store would take its records for lost, and delete them.
    static func isUnread(in directory: URL) -> Bool {
        do {
            for folder in [directory, directory.appendingPathComponent(SharedNotesSync.folderName, isDirectory: true)] {
                for item in try contents(of: folder) {
                    guard item.hasDirectoryPath else {
                        try probe(item)
                        continue
                    }
                    try probe(item.appendingPathComponent("state.json"))
                    try probe(item.appendingPathComponent("choices.json"))
                    try contents(of: item.appendingPathComponent(zonesFolderName, isDirectory: true)).forEach(probe)
                }
            }
            return false
        } catch {
            return true
        }
    }

    private static func contents(of folder: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    private static func probe(_ file: URL) throws {
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            _ = try handle.read(upToCount: 1)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return
        }
    }
}
