import Foundation

/// A transfer's own copies: of the item, file by file, and taking back what a failed or cancelled one made
/// (`TransferPlan`).
extension TransferPlan {
    /// Stops the transfer, throwing `CancellationError`, once its progress is cancelled.
    func checkCancelled() throws {
        guard !progress.isCancelled else {
            throw CancellationError()
        }
    }

    /// Copies the item to `destination`, a folder file by file (`FolderCopier`), everything in it, listed as it's
    /// copied; then commits the transfer, or, cancelled meanwhile, removes the copy. Each file's read is coordinated, at
    /// about a millisecond each, as only that reaches a file a cloud provider downloads first, which Cancel then stops;
    /// one coordination for the whole folder wouldn't.
    func copyItem() throws {
        let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        if values?.isDirectory == true, values?.isSymbolicLink != true {
            let inventory = try FolderCopier.scan(item, contents: .everything) { progress.isCancelled }
            try FolderCopier.copy(inventory, from: item, into: destination, progress: progress, commits: true)
        } else {
            try CoordinatedFiles.copy(item, to: destination, progress: progress) { [progress] in
                progress.advance(by: Int64(values?.fileSize ?? 0))
            }
        }
    }

    /// Removes what a failed transfer made, newest first: its image copies, and its folders only once they're empty,
    /// so a file something else put in one meanwhile (an image pasted there, another window's transfer) stays.
    static func removeCreated(_ created: [URL]) {
        for url in created.reversed() {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: url)
                }
            } else {
                // Coordinated, as every delete in a workspace is: another app may already be presenting the copy.
                try? CoordinatedFiles.delete(url) { try FileManager.default.removeItem(at: $0) }
            }
        }
    }
}
