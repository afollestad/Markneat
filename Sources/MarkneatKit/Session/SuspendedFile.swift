import Foundation

/// A file as its presenter was withdrawn, to find it again should it move meanwhile, unheard.
struct SuspendedFile {
    private let node: FileNode
    /// For a volume that can't look a file up by its number. Not first: it gives whatever file is at the path now.
    private let bookmark: Data?
    /// Where sync put it since, which finds one it also wrote anew.
    private(set) var movedTo: URL?

    init?(_ url: URL) {
        guard let node = FileNode(of: url) else {
            return nil
        }
        self.node = node
        bookmark = try? url.bookmarkData()
    }

    mutating func moved(to url: URL) {
        movedTo = url
    }

    /// Where the file is now, or what's at its path should it be gone, as when another writer replaced it.
    var current: URL? {
        if let url = node.url {
            return url
        }
        if let movedTo, FileManager.default.fileExists(atPath: movedTo.path) {
            return movedTo
        }
        var isStale = false
        return bookmark.flatMap { try? URL(resolvingBookmarkData: $0, options: [.withoutUI], bookmarkDataIsStale: &isStale) }
    }
}
