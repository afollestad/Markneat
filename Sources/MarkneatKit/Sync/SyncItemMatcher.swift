import Foundation

/// Matches what a workspace's folder holds to the records syncing it, so a rename or move keeps its record, and with
/// it its history on every Mac: by path, ignoring case as the volume does; then an item that moved, by its file
/// identifier; then, `byContent`, a file copied and deleted, as `git` moves one, by its content. What's left over is new
/// (`unmatched`), and every entry nothing matched is gone (`vanished`).
struct SyncItemMatcher {
    private(set) var matched: [SyncRecordID: ScannedItem] = [:]
    private(set) var vanished: [SyncRecordID: SyncBaseStore.Entry]
    private(set) var unmatched: [ScannedItem] = []

    init(items: [ScannedItem], entries: [SyncRecordID: SyncBaseStore.Entry], byContent: Bool = true) {
        vanished = entries.filter { $0.key.name != SyncRecordID.workspaceName }
        matchPaths(items)
        matchFileIDs()
        if byContent {
            matchDigests()
        }
    }

    private mutating func matchPaths(_ items: [ScannedItem]) {
        var byPath: [String: SyncRecordID] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key < $1.key }) where byPath[entry.path.lowercased()] == nil {
            byPath[entry.path.lowercased()] = id
        }
        for item in items {
            if let id = byPath[item.path.lowercased()], vanished[id]?.isFolder == item.isFolder {
                take(id, item)
                byPath[item.path.lowercased()] = nil
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func matchFileIDs() {
        var byFileID: [UInt64: SyncRecordID] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key < $1.key }) {
            if let fileID = entry.fileID {
                byFileID[fileID] = id
            }
        }
        let candidates = unmatched
        unmatched = []
        for item in candidates {
            if let fileID = item.fileID, let id = byFileID[fileID], vanished[id]?.isFolder == item.isFolder {
                take(id, item)
                byFileID[fileID] = nil
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func matchDigests() {
        var byDigest: [String: [SyncRecordID]] = [:]
        for (id, entry) in vanished.sorted(by: { $0.key > $1.key }) where !entry.isFolder {
            if let digest = entry.digest {
                byDigest[digest, default: []].append(id)
            }
        }
        let candidates = unmatched
        unmatched = []
        for item in candidates {
            if !item.isFolder, let digest = item.digest, var ids = byDigest[digest], let id = ids.popLast() {
                byDigest[digest] = ids
                take(id, item)
            } else {
                unmatched.append(item)
            }
        }
    }

    private mutating func take(_ id: SyncRecordID, _ item: ScannedItem) {
        matched[id] = item
        vanished[id] = nil
    }
}
