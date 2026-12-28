import Foundation
import Testing

@testable import MarkneatKit

struct SyncItemMatcherTests {
    /// Each path's file identifier, a folder's path ending in `/`, and where each entry is expected now. `Plan.md`, wherever
    /// it is, is in a share, unless `isShared` is `false`; `Temp.md` is one the server never had.
    struct Case {
        let entries: [String: UInt64]
        let items: [String: UInt64]
        let expected: [String: String]
        var isShared = true

        init(_ entries: [String: UInt64], _ items: [String: UInt64], _ expected: [String: String], isShared: Bool = true) {
            (self.entries, self.items, self.expected, self.isShared) = (entries, items, expected, isShared)
        }
    }

    @Test(arguments: [
        Case(["Plan.md": 1], ["Party.md": 1, "Plan.md": 2], ["Plan.md": "Party.md"]),
        Case(["Plan.md": 1], ["Party.md": 1, "Plan.md": 2], ["Plan.md": "Plan.md"], isShared: false),
        Case(["Plan.md": 1, "B.md": 2], ["Plan.md": 2, "B.md": 1], ["Plan.md": "B.md", "B.md": "Plan.md"]),
        // An editor's backup, and one that writes a new file over the old, or moves one it made beside it.
        Case(["Plan.md": 1], ["Plan.md~": 1, "Plan.md": 2], ["Plan.md": "Plan.md"]),
        Case(["Plan.md": 1], ["Plan.md.bak": 1, "Plan.md": 2], ["Plan.md": "Plan.md"]),
        Case(["Plan.md": 1], ["Plan.md": 2], ["Plan.md": "Plan.md"]),
        Case(["Plan.md": 1, "Plan.md.tmp": 2], ["Plan.md": 2], ["Plan.md": "Plan.md"]),
        // Its name given to another, its own gone.
        Case(["Plan.md": 1, "Draft.md": 2], ["Plan.md": 2], ["Draft.md": "Plan.md"]),
        Case(["Plan.md": 1, "Unsent.md": 2], ["Plan.md": 2], ["Unsent.md": "Plan.md"]),
        Case(["Plan.md": 1, "Old.md": 2], ["Old.md": 1, "Plan.md": 3], ["Plan.md": "Old.md"]),
        Case(["Trip/": 1, "Trip/Plan.md": 2, "Work/": 3, "Work/A.md": 4], ["Old/": 1, "Old/Plan.md": 2, "Trip/": 3, "Trip/A.md": 4],
             ["Trip/": "Trip/", "Trip/Plan.md": "Old/Plan.md", "Work/A.md": "Trip/A.md"])
    ])
    func aSharedFileIsFollowed(_ test: Case) {
        let (entries, items, expected) = (test.entries, test.items, test.expected)
        let zone = SyncZone.workspace(.notes)
        var ids: [SyncRecordID: String] = [:]
        var synced: [SyncRecordID: SyncBaseStore.Entry] = [:]
        for (path, fileID) in entries {
            let item = Self.item(path, fileID)
            let id = SyncRecordID.make(item.isFolder ? .folder : .file, in: zone)
            ids[id] = path
            synced[id] = SyncBaseStore.Entry(path: item.path, isFolder: item.isFolder, fileID: fileID)
        }
        let matcher = SyncItemMatcher(
            items: items.map { Self.item($0.key, $0.value) }, entries: synced,
            shared: Dictionary(uniqueKeysWithValues: ids.filter { test.isShared && $0.value.hasSuffix("Plan.md") }.map { ($0.key, $0.key) }),
            agreed: Set(ids.filter { !["Plan.md.tmp", "Unsent.md"].contains($0.value) }.keys)
        )

        var found: [String: String] = [:]
        for (id, item) in matcher.matched {
            found[ids[id] ?? ""] = item.path + (item.isFolder ? "/" : "")
        }
        #expect(found == expected)
        #expect(matcher.vanished.count == entries.count - expected.count)
        #expect(matcher.unmatched.count == items.count - expected.count)
    }

    /// What tells a file apart once its identifier can't: a save gives it a new one, and another volume gives its old one to
    /// something else.
    @Test
    func aFileIsKnownByWhenItWasCreatedToo() {
        let (mine, other, saved) = (Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 2), Date(timeIntervalSince1970: 3))
        let entry = SyncBaseStore.Entry(path: "Plan.md", isFolder: false, digest: "old", modified: mine, fileID: 1, created: mine)
        let id = SyncRecordID.make(.file, in: .workspace(.notes))
        let found = { (items: [ScannedItem]) in
            SyncItemMatcher(items: items, entries: [id: entry], shared: [id: id]).matched[id]?.path
        }
        let item = { (path: String, fileID: UInt64, created: Date, modified: Date) in
            ScannedItem(path: path, isFolder: false, modified: modified, fileID: fileID, created: created)
        }

        // Saved and renamed, or a copy edited as another app replaced the file: neither is taken for it.
        #expect(found([item("Party.md", 2, mine, saved), item("Plan.md", 3, other, saved)]) == nil)
        #expect(found([item("Party.md", 1, other, saved), item("Plan.md", 3, mine, saved)]) == "Plan.md")
        // A copy made before another app replaced the file.
        #expect(found([item("Plan copy.md", 2, mine, mine), item("Plan.md", 3, other, saved)]) == "Plan.md")
        #expect(found([item("Plan.md~", 2, mine, saved), item("Plan.md", 3, other, saved)]) == "Plan.md")
    }

    private static func item(_ path: String, _ fileID: UInt64) -> ScannedItem {
        let isFolder = path.hasSuffix("/")
        return ScannedItem(path: isFolder ? String(path.dropLast()) : path, isFolder: isFolder, fileID: fileID)
    }
}
