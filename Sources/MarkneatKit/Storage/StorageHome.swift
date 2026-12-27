import Foundation

/// Which folder holds Markneat's storage, by file number, as kept beside sync's records. The list of workspaces keeps one too
/// (`InternalWorkspaceRegistry`): when both name the same other folder, both were copied from it together.
enum StorageHome {
    /// `nil` for anything but a folder. It stays through a rename, and a copy gets another.
    static func number(of folder: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder.resolvingSymlinksInPath().path)
        return attributes?[.type] as? FileAttributeType == .typeDirectory ? (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value : nil
    }

    static func saved(in syncDirectory: URL) -> UInt64? {
        (try? String(contentsOf: file(in: syncDirectory), encoding: .utf8)).flatMap(UInt64.init)
    }

    static func save(in syncDirectory: URL) throws {
        let number = number(of: syncDirectory.deletingLastPathComponent())
        if let number, number != saved(in: syncDirectory) {
            try Data(String(number).utf8).write(to: file(in: syncDirectory), options: .atomic)
        }
    }

    private static func file(in syncDirectory: URL) -> URL {
        syncDirectory.appendingPathComponent("home")
    }
}
