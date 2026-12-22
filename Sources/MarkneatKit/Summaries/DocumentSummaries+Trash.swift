/// Files put in the Trash, and back.
extension DocumentSummaries {
    /// Markneat moved the item at real path `path` to the Trash: the summaries this launch has of its files leave the disk
    /// now, rather than lingering until newer ones push them out.
    public func itemTrashed(at path: String) {
        adopt(path)
        countTrashes(under: path) { $0 += 1 }
    }

    /// What `itemTrashed(at:)` was told of came back to real path `path`, as Put Back does.
    public func itemPutBack(at path: String) {
        countTrashes(under: path) { $0 = max($0 - 1, 0) }
    }

    private func countTrashes(under path: String, _ change: (inout Int) -> Void) {
        let prefix = path + "/"
        for (key, var entry) in entries where key == path || key.hasPrefix(prefix) {
            change(&entry.trashes)
            entries[key] = entry
        }
        keptChanged()
    }
}
