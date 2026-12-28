/// Files put in the Trash, and back, or gone.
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

    /// The files at real paths `paths` aren't there anymore, as another app moved or deleted them: their lines leave the disk,
    /// as no lock where they are now would clear them. This launch still has them, for the same text found elsewhere.
    public func filesGone(at paths: [String]) {
        for path in paths {
            adopt(path)
            if entries[path]?.isGone == false {
                entries[path]?.isGone = true
                keptChanged()
            }
        }
    }

    /// A note was locked, maybe one moved from where a line is still kept of it, told of or not: the lines of files that
    /// aren't there anymore leave the disk.
    func dropGoneLines() {
        goneCheckIsDue = true
        goneCheck = goneCheck ?? Task { [isThere] in
            while goneCheckIsDue {
                goneCheckIsDue = false
                let paths = entries.filter { !$0.value.isLocked && !$0.value.isGone && $0.value.trashes == 0 }.map(\.key)
                let gone = await withCheckedContinuation { continuation in
                    looking.async { continuation.resume(returning: paths.filter { !isThere($0) }) }
                }
                filesGone(at: gone)
            }
            goneCheck = nil
        }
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
