import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Tags across launches (`TagIndexStore`).
extension WorkspaceTagIndexTests {
    @Test
    func aRelaunchReadsOnlyChangedFilesAndKeepsEvictedOnesTags() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        let paths = ["A.md", "B.md", "C.md"]
        paths.forEach { reader.set($0, [String($0.prefix(1))]) }
        await indexed(paths, store: store).flush()

        reader.set("B.md", ["b2"])
        reader.setUnreadable("C.md")
        let index = makeIndex(store: store)
        await index.load()
        #expect(index.tags(for: "B.md").tags == ["B"])
        index.reconcile(with: files(paths))
        await index.settled()
        #expect(reader.contentReads == 4)
        #expect(paths.map { index.tags(for: $0).tags } == [["A"], ["b2"], ["C"]])
    }

    @Test
    func aReconcileBeforeTheLoadWaitsForWhatWasKept() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        let paths = ["A.md", "B.md"]
        paths.forEach { reader.set($0, [String($0.prefix(1))]) }
        await indexed(paths, store: store).flush()

        reader.set("B.md", ["b2"])
        let index = makeIndex(store: store)
        index.reconcile(with: files(paths))
        await index.load()
        await index.settled()
        #expect(reader.contentReads == 3)
        #expect(paths.map { index.tags(for: $0).tags } == [["A"], ["b2"]])
    }

    @Test
    func tagsReadByAnotherVersionAreReadAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = folder.url.appendingPathComponent("tags.json")
        let store = TagIndexStore(url: url)
        reader.set("A.md", ["a"])
        await indexed(["A.md"], store: store).flush()
        #expect(store.load().count == 1)

        let older = try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "\"reader\":\(FrontMatterFields.version)", with: "\"reader\":0")
        try Data(older.utf8).write(to: url)
        #expect(store.load().isEmpty)
    }

    @Test
    func cachesUnusedForMonthsArePruned() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let used = TagIndexStore(url: folder.url.appendingPathComponent("used.json"))
        let unused = TagIndexStore(url: folder.url.appendingPathComponent("unused.json"))
        for store in [used, unused] {
            store.save([TagIndexStore.Kept(path: "A.md", stamp: SummaryStamp(size: 0, modified: 0, modifiedNanoseconds: 0, inode: 1), tags: ["a"])])
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: store.url.path)
        }
        // Loading marks a cache used.
        _ = used.load(now: now.addingTimeInterval(-TagIndexStore.unusedLifetime + 60))

        let opening = TagIndexStore(url: folder.url.appendingPathComponent("opening.json"))
        opening.save([])
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: opening.url.path)

        TagIndexStore.prune(folder.url, keeping: ["opening.json"], now: now)
        #expect(FileManager.default.fileExists(atPath: used.url.path))
        #expect(!FileManager.default.fileExists(atPath: unused.url.path))
        // A window opening now hasn't loaded its cache yet.
        #expect(FileManager.default.fileExists(atPath: opening.url.path))
    }

    @Test
    func eachWorkspaceKeepsItsOwnTags() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let notes = profile.tagIndexURL(for: .internal(WorkspaceID(rawValue: "notes")))
        let folder = profile.tagIndexURL(for: .folder(FolderLocation(path: "/Users/me/Notes", bookmark: Data())))
        #expect(notes != folder)
        #expect(notes.deletingLastPathComponent() == profile.tagIndexesDirectory)
        #expect(!folder.path.contains("Notes"))
    }

    /// Its editor's tags no longer hold off the disk's.
    @Test
    func aNoteLockedWhileOpenLosesItsTags() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        reader.set("A.md", ["travel"])
        let index = await indexed(["A.md"], store: store)
        let shown = index.tags(for: "A.md")
        index.setLiveTags(["travel", "japan"], for: "A.md")

        reader.set("A.md", [])
        index.notesLocked(["A.md"])
        #expect(shown.tags.isEmpty)
        #expect(index.catalog.isEmpty)
        await index.settled()
        await index.flush()
        #expect(store.load().flatMap(\.tags).isEmpty)
        reader.set("A.md", ["plain"])
        index.recheck(["A.md"])
        await index.settled()
        #expect(shown.tags == ["plain"])
    }

    /// Renamed elsewhere, then locked, as the app is suspended: its editor hears neither.
    @Test(arguments: [["travel"], ["travel", "alps"]])
    func anOpenNotesTagsLeaveTheDiskAsOthersLock(live: [String]) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        reader.set("A.md", ["travel"])
        reader.set("B.md", ["japan"])
        let index = await indexed(["A.md", "B.md"], store: store)
        await index.flush()
        index.setLiveTags(live, for: "A.md")
        #expect(Set(store.load().flatMap(\.tags)) == ["travel", "japan"])

        await index.forgetChangedTags()
        #expect(store.load().flatMap(\.tags) == ["japan"])
        #expect(index.tags(for: "A.md").tags == live)
    }

    /// As when its workspace was renamed in the same fetch, or its window is still opening.
    @Test
    func anIndexNotLoadedYetForgetsTheTagsOfAFileChangedSince() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        reader.set("A.md", ["travel"])
        await indexed(["A.md"], store: store).flush()
        #expect(store.load().flatMap(\.tags) == ["travel"])

        reader.set("A.md", [])
        await makeIndex(store: store).forgetChangedTags()
        #expect(store.load().flatMap(\.tags).isEmpty)
    }

    @Test
    func aReadFromBeforeTheLockBringsNoTagsBack() async throws {
        reader.set("A.md", ["travel"])
        reader.set("B.md", [])
        let index = await indexed(["A.md", "B.md"])
        reader.set("A.md", ["japan"])
        reader.hold("B.md")
        // A's read is done once B's is held, but not taken yet.
        index.recheck(["A.md", "B.md"])
        try await waitUntil { reader.holds.holding == 1 }

        reader.set("A.md", [])
        index.notesLocked(["A.md"])
        reader.letGo()
        await index.settled()
        #expect(index.tags(for: "A.md").tags.isEmpty)
    }
}
