import Foundation

enum ReplacementFolder {
    /// Makes a folder for the file that `replaceItemAt` then swaps in at `url`, on the same volume: a swap can't cross
    /// volumes. The caller deletes it.
    ///
    /// A network share gets a hidden one beside `url`. macOS's own is a visible "(A Document Being Saved By …)" there,
    /// which the sidebar would list for as long as the save takes.
    static func make(for url: URL) throws -> URL {
        let folder = url.deletingLastPathComponent()
        let isLocal = (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal
        return try make(for: url, onNetworkShare: isLocal == false)
    }

    static func make(for url: URL, onNetworkShare: Bool) throws -> URL {
        let fileManager = FileManager.default
        if onNetworkShare {
            let hidden = url.deletingLastPathComponent().appendingPathComponent(".markneat-\(UUID().uuidString)", isDirectory: true)
            if (try? fileManager.createDirectory(at: hidden, withIntermediateDirectories: false)) != nil {
                return hidden
            }
        }
        // Asked by the file, not its folder: for a share's top folder, macOS gives one on the startup disk.
        return try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
    }
}
