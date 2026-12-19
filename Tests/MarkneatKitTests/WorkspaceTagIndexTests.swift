import Foundation
import Synchronization
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What the sidebar's tag index reads, and when.
@MainActor
@Suite(.timeLimit(.minutes(5)))
struct WorkspaceTagIndexTests {
    let clock = ManualClock()
    let reader = FakeTagReader()
    let root = URL(fileURLWithPath: "/w")

    func makeIndex(store: TagIndexStore? = nil) -> WorkspaceTagIndex {
        WorkspaceTagIndex(root: root, store: store, clock: clock) { [reader] path, known in reader.read(path, known: known) }
    }

    func files(_ paths: [String], folders: [String] = []) -> WorkspaceFileIndex {
        WorkspaceFileIndex(root: root, rootRealPath: "/w", files: paths, folders: folders)
    }

    /// Indexes `paths`, returning once every one is checked.
    func indexed(_ paths: [String], store: TagIndexStore? = nil) async -> WorkspaceTagIndex {
        let index = makeIndex(store: store)
        await index.load()
        index.reconcile(with: files(paths))
        await index.settled()
        return index
    }

    @Test
    func everyFileIsReadOnceThenOnlyWhenItChanges() async throws {
        reader.set("A.md", ["travel"])
        reader.set("B.md", [])
        let index = await indexed(["A.md", "B.md"])
        #expect(index.isComplete)
        #expect(index.tags(for: "A.md").tags == ["travel"])
        #expect(reader.contentReads == 2)

        reader.set("B.md", ["japan"])
        index.filesChanged([WorkspaceFileEvent(path: "/w/B.md", flags: .modified)], in: files(["A.md", "B.md"]))
        await index.settled()
        #expect(reader.reads == ["/w/A.md", "/w/B.md", "/w/B.md"])
        #expect(index.tags(for: "B.md").tags == ["japan"])
    }

    @Test
    func theCatalogCountsTagsIgnoringCaseAsTheFirstFileSpellsThem() async throws {
        reader.set("A.md", ["Travel", "japan"])
        reader.set("B.md", ["travel"])
        reader.set("C.md", [])
        let index = await indexed(["A.md", "B.md", "C.md"])
        #expect(index.catalog.map { "\($0.name) \($0.count)" } == ["japan 1", "Travel 2"])
        #expect(index.matchingFiles(["travel"], in: ["B.md", "A.md", "C.md"]) == ["B.md", "A.md"])
        #expect(index.matchingFiles(["travel", "japan"], in: ["A.md", "B.md", "C.md"]) == ["A.md"])
        #expect(index.matchingFiles([], in: ["A.md", "C.md"]) == ["A.md", "C.md"])
        #expect(index.matchingFiles(["travel"]) == ["A.md", "B.md"])
    }

    @Test
    func aFilterNoNoteCarriesStaysInTheCatalogCountingNone() async throws {
        reader.set("A.md", ["travel"])
        let index = await indexed(["A.md"])
        #expect(index.catalog(including: ["TRAVEL", "Gone"]).map { "\($0.name) \($0.count)" } == ["Gone 0", "travel 1"])
    }

    @Test
    func reorderedOrTrashedFilesBumpTheRevision() async throws {
        reader.set("A.md", ["travel"])
        reader.set("B.md", ["travel"])
        let index = await indexed(["A.md", "B.md"])
        let revision = index.revision

        index.reconcile(with: files(["B.md", "A.md"]))
        #expect(index.revision > revision)
        #expect(index.matchingFiles(["travel"]) == ["B.md", "A.md"])
        let reordered = index.revision
        index.itemRemoved("B.md")
        #expect(index.revision > reordered)
        #expect(index.matchingFiles(["travel"]) == ["A.md"])
        #expect(index.tags(for: "B.md").tags.isEmpty)
    }

    @Test
    func aRowSeesItsTagsChange() async throws {
        reader.set("A.md", ["travel"])
        let index = await indexed(["A.md"])
        let row = index.tags(for: "A.md")
        let revision = index.revision

        reader.set("A.md", ["travel", "japan"])
        index.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: .modified)], in: files(["A.md"]))
        await index.settled()
        #expect(row.tags == ["travel", "japan"])
        #expect(index.revision == revision + 1)

        // Read again, unchanged.
        reader.set("A.md", ["travel", "japan"])
        index.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: .modified)], in: files(["A.md"]))
        await index.settled()
        #expect(index.revision == revision + 1)
    }

    @Test
    func untaggedFilesLeaveTheRevisionAlone() async throws {
        reader.set("A.md", [])
        reader.set("B.md", [])
        reader.set("C.md", ["t"])
        let index = await indexed(["A.md", "B.md", "C.md"])
        #expect(index.revision == 1)

        reader.set("A.md", [])
        reader.set("D.md", [])
        index.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: .modified)], in: files(["A.md", "B.md", "C.md"]))
        index.reconcile(with: files(["A.md", "C.md", "D.md"]))
        await index.settled()
        #expect(index.revision == 1)
    }

    @Test
    func aFolderEventChecksTheFilesBelowItAndARescanChecksAll() async throws {
        for path in ["Trips/A.md", "Trips/Japan/B.md", "C.md"] {
            reader.set(path, [])
        }
        let listed = files(["C.md", "Trips/A.md", "Trips/Japan/B.md"], folders: ["Trips", "Trips/Japan"])
        let index = await indexed(listed.files)

        index.filesChanged([WorkspaceFileEvent(path: "/w/Trips/Japan", flags: [.renamed, .isDirectory])], in: listed)
        await index.settled()
        #expect(reader.reads.dropFirst(3) == ["/w/Trips/Japan/B.md"])

        index.filesChanged([WorkspaceFileEvent(path: "/w/Trips", flags: .mustRescan)], in: listed)
        await index.settled()
        #expect(reader.reads.count == 7)
        #expect(reader.contentReads == 3)
    }

    @Test
    func reconcilingForgetsRemovedFilesAndReadsOnlyNewOnes() async throws {
        reader.set("A.md", ["travel"])
        reader.set("B.md", ["food"])
        let index = await indexed(["A.md", "B.md"])
        let row = index.tags(for: "B.md")

        reader.set("C.md", ["food"])
        index.reconcile(with: files(["A.md", "C.md"]))
        await index.settled()
        #expect(row.tags.isEmpty)
        #expect(reader.reads.dropFirst(2) == ["/w/C.md"])
        #expect(index.catalog.map(\.name) == ["food", "travel"])
        #expect(index.matchingFiles(["food"], in: ["A.md", "B.md", "C.md"]) == ["C.md"])
    }

    @Test
    func aMovedFolderKeepsItsFilesTags() async throws {
        reader.set("Trips/A.md", ["travel"])
        let index = await indexed(["Trips/A.md"])

        let old = index.tags(for: "Trips/A.md")
        index.itemMoved(from: "Trips", to: "Travel")
        #expect(old.tags.isEmpty)
        #expect(index.tags(for: "Travel/A.md").tags == ["travel"])
        #expect(index.matchingFiles(["travel"], in: ["Travel/A.md"]) == ["Travel/A.md"])
    }

    @Test
    func anEditorsTagsFollowItsFileAsItMoves() async throws {
        reader.set("Trips/A.md", ["travel"])
        let index = await indexed(["Trips/A.md"])
        index.setLiveTags(["travel", "japan"], for: "Trips/A.md")

        index.itemMoved(from: "Trips", to: "Travel")
        reader.set("Travel/A.md", ["travel"])
        index.filesChanged([WorkspaceFileEvent(path: "/w/Travel/A.md", flags: .renamed)], in: files(["Travel/A.md"]))
        await index.settled()
        #expect(index.tags(for: "Travel/A.md").tags == ["travel", "japan"])
    }

    /// Held before its first read, so it has no entry to move.
    @Test
    func anUnreadFileAnEditorHoldsFollowsItsMove() async throws {
        reader.set("Untitled.md", [])
        reader.hold("Untitled.md")
        let index = makeIndex()
        index.reconcile(with: files(["Untitled.md"]))
        try await waitUntil { reader.holds.holding == 1 }
        index.setLiveTags([], for: "Untitled.md")
        reader.letGo()
        await index.settled()

        index.itemMoved(from: "Untitled.md", to: "Kyoto.md")
        reader.set("Untitled.md", ["new"])
        index.reconcile(with: files(["Kyoto.md", "Untitled.md"]))
        await index.settled()
        #expect(index.tags(for: "Untitled.md").tags == ["new"])
    }

    @Test
    func anEditorsTagsStandUntilItLetsGo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        reader.set("A.md", ["travel"])
        reader.set("B.md", [])
        let index = await indexed(["A.md", "B.md"], store: store)
        let row = index.tags(for: "A.md")

        index.setLiveTags(["travel", "japan"], for: "A.md")
        index.setLiveTags(["food"], for: "Elsewhere.md")
        #expect(row.tags == ["travel", "japan"])
        #expect(index.catalog.map(\.name) == ["japan", "travel"])
        index.filesChanged([WorkspaceFileEvent(path: "/w/A.md", flags: .modified)], in: files(["A.md", "B.md"]))
        await index.settled()
        #expect(row.tags == ["travel", "japan"])
        await index.flush()
        #expect(store.load().map(\.path) == ["B.md"])

        reader.set("A.md", ["travel", "japan", "kyoto"])
        index.setLiveTags(nil, for: "A.md")
        await index.settled()
        #expect(row.tags == ["travel", "japan", "kyoto"])
    }

    /// A row that shows before its file's turn moves it to the front.
    @Test
    func aRowsFileIsReadNext() async throws {
        let paths = ["A.md", "B.md", "C.md", "D.md"]
        paths.forEach { reader.set($0, []) }
        reader.hold("A.md")
        let index = makeIndex()
        index.reconcile(with: files(paths))
        try await waitUntil { reader.holds.holding == 1 }

        _ = index.tags(for: "D.md")
        reader.letGo()
        await index.settled()
        #expect(reader.reads == ["/w/A.md", "/w/D.md", "/w/B.md", "/w/C.md"])
    }

    /// As the sidebar's rows do, showing cached tags while the crawl runs.
    @Test
    func rowsShownBeforeTheFirstReconcileAreReadFirst() async throws {
        let paths = ["A.md", "B.md", "C.md", "D.md"]
        paths.forEach { reader.set($0, []) }
        let index = makeIndex()
        let row = index.tags(for: "D.md")
        index.reconcile(with: files(paths))
        await index.settled()
        #expect(reader.reads == ["/w/D.md", "/w/A.md", "/w/B.md", "/w/C.md"])
        _ = row
    }

    @Test
    func anEmptyWorkspaceIsComplete() {
        let index = makeIndex()
        index.reconcile(with: files([]))
        #expect(index.isComplete)
    }

    /// Results reach rows in batches as the scan goes, without waiting for it to end.
    @Test
    func aFullBatchShowsAtOnce() async throws {
        let paths = (0...TagScan.batchSize).map { String(format: "%03d.md", $0) }
        paths.forEach { reader.set($0, ["t"]) }
        reader.hold(paths[TagScan.batchSize])
        let index = makeIndex()
        let first = index.tags(for: paths[0])
        index.reconcile(with: files(paths))
        try await waitUntil { first.tags == ["t"] }
        #expect(!index.isComplete)
        reader.letGo()
        await index.settled()
        #expect(index.isComplete)
        #expect(index.catalog.first?.count == paths.count)
    }

    @Test
    func aPartBatchShowsAfterTheBatchDelay() async throws {
        reader.set("A.md", ["t"])
        reader.set("B.md", ["t"])
        reader.hold("B.md")
        let index = makeIndex()
        let first = index.tags(for: "A.md")
        index.reconcile(with: files(["A.md", "B.md"]))
        try await waitUntil { reader.holds.holding == 1 }
        #expect(first.tags.isEmpty)

        await clock.waitForSleepers(1)
        clock.advance(by: WorkspaceTagIndex.batchDelay)
        try await waitUntil { first.tags == ["t"] }
        reader.letGo()
        await index.settled()
    }

    @Test
    func aDroppedIndexStopsReading() async throws {
        let paths = ["A.md", "B.md", "C.md"]
        paths.forEach { reader.set($0, []) }
        reader.hold("A.md")
        var index: WorkspaceTagIndex? = makeIndex()
        index?.reconcile(with: files(paths))
        try await waitUntil { reader.holds.holding == 1 }
        let scan = try #require(index?.scan)

        index = nil
        reader.letGo()
        await scan.finished()
        #expect(reader.reads == ["/w/A.md"])
    }

    @Test
    func stoppingKeepsWhatWasReadForTheStore() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = TagIndexStore(url: folder.url.appendingPathComponent("tags.json"))
        let paths = ["A.md", "B.md", "C.md"]
        paths.forEach { reader.set($0, ["t"]) }
        reader.hold("B.md")
        let index = makeIndex(store: store)
        await index.load()
        index.reconcile(with: files(paths))
        try await waitUntil { reader.holds.holding == 1 }

        index.stop()
        reader.letGo()
        await index.scan.finished()
        await index.flush()
        #expect(reader.reads == ["/w/A.md", "/w/B.md"])
        #expect(store.load().first?.path == "A.md")
    }
}

/// A file system of tagged files, whose reads a test can hold on the scan's queue.
final class FakeTagReader: Sendable {
    /// When a read is held, for `waitUntil`.
    let holds: HoldState
    private struct State {
        var files: [String: (stamp: SummaryStamp, tags: [String])] = [:]
        var unreadable: Set<String> = []
        var reads: [String] = []
        var contentReads = 0
        var nextInode: UInt64 = 1
        var held: String?
    }

    private let state = Mutex(State())
    private let release = DispatchSemaphore(value: 0)

    @MainActor
    init() {
        holds = HoldState()
    }

    var reads: [String] {
        state.withLock { $0.reads }
    }

    /// Reads past an unchanged stamp.
    var contentReads: Int {
        state.withLock { $0.contentReads }
    }

    /// `path`, from the root, now with `tags`.
    func set(_ path: String, _ tags: [String]) {
        state.withLock { state in
            state.nextInode += 1
            state.files["/w/" + path] = (SummaryStamp(size: 0, modified: 0, modifiedNanoseconds: 0, inode: state.nextInode), tags)
            state.unreadable.remove("/w/" + path)
        }
    }

    func setUnreadable(_ path: String) {
        state.withLock { _ = $0.unreadable.insert("/w/" + path) }
    }

    /// Holds the read of `path` until `letGo()`, or for at most 30 seconds, so a broken test ends rather than hangs.
    func hold(_ path: String) {
        state.withLock { $0.held = "/w/" + path }
    }

    func letGo() {
        release.signal()
    }

    func read(_ path: String, known: SummaryStamp?) -> TagRead {
        let holds = state.withLock { state in
            state.reads.append(path)
            guard state.held == path else {
                return false
            }
            state.held = nil
            return true
        }
        if holds {
            let shown = self.holds
            Task { @MainActor in
                shown.holding += 1
            }
            _ = release.wait(timeout: .now() + 30)
        }
        return state.withLock { state in
            if state.unreadable.contains(path) {
                return .unreadable
            }
            guard let file = state.files[path] else {
                return .gone
            }
            if file.stamp == known {
                return .unchanged
            }
            state.contentReads += 1
            return .read(file.stamp, file.tags)
        }
    }
}
