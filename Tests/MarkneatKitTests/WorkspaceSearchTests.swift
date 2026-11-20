import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Quick Open's matching and file index, and workspace search.
struct WorkspaceSearchTests {
    /// The best of several candidates for each query, as Quick Open ranks them.
    @Test(arguments: [
        ("qo", ["aquarium/photos.md", "QuickOpen.md"], "QuickOpen.md"),
        ("japan", ["Trips/Japan.md", "Journal/a-p-a-n.md", "japanese/notes.md"], "Trips/Japan.md"),
        ("trip japan", ["Trips/Japan.md", "Japan/trip.md.bak.md"], "Trips/Japan.md"),
        ("note", ["n/o/t/e.md", "Notes.md"], "Notes.md"),
        ("cafe", ["Café.md", "cave.md"], "Café.md"),
        ("ws", ["WorkspaceSearch.md", "news.md"], "WorkspaceSearch.md")
    ])
    func rankingPrefersNamesWordStartsAndRuns(query: String, candidates: [String], best: String) {
        let matcher = FuzzyMatcher(query: query)
        let ranked = candidates.compactMap { candidate in matcher.match(candidate).map { (candidate, $0.score) } }
            .sorted { $0.1 > $1.1 }
        #expect(ranked.first?.0 == best)
    }

    /// Every query character lands in order, case and accents aside; one out of order, or missing, doesn't match.
    @Test
    func matchesAreSubsequencesWithTheirPositions() throws {
        let matcher = FuzzyMatcher(query: "TJ")
        let match = try #require(matcher.match("Trips/Japan.md"))
        #expect(match.positions == [0, 6])
        #expect(FuzzyMatcher(query: "jt").match("Trips/Japan.md") == nil)
        #expect(FuzzyMatcher(query: "xyz").match("Trips/Japan.md") == nil)
        #expect(FuzzyMatcher(query: "  ").isEmpty)
        // A run the query spells out lands on the run, not on the first scattered letters.
        #expect(FuzzyMatcher(query: "plan").match("a-p-l-a-n/plans.md")?.positions == [10, 11, 12, 13])
    }

    /// The crawl finds Markdown files below the root and nowhere it shouldn't look.
    @Test
    func crawlSkipsDotfilesNodeModulesAndOtherFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let paths = [
            "b.md", "A.markdown", "notes.txt", ".hidden.md", ".git/x.md", "node_modules/pkg/README.md", "Trips/Japan.md", "Trips/.obsidian/y.md",
            "Trips 2/x.txt", "Trips/2026/Kyoto/x.txt", "Tool.app/Contents/x.txt"
        ]
        for path in paths {
            try folder.write("", to: path)
        }
        let index = await WorkspaceFileIndex.crawl(folder.url)
        #expect(index.files == ["A.markdown", "b.md", "Trips/Japan.md"])
        // Each folder just before what's in it, as the sidebar lists them; an app is a file there.
        #expect(index.folders == ["Trips", "Trips/2026", "Trips/2026/Kyoto", "Trips 2"])
    }

    /// FSEvents' changes come and go from the index without a crawl: files, and folders with what's in them.
    @Test
    func eventsUpdateTheIndex() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "a.md")
        try folder.write("", to: "Old/x.md")
        var index = await WorkspaceFileIndex.crawl(folder.url)
        let real = index.rootRealPath
        try folder.write("", to: "b.md")
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Old"), to: folder.url.appendingPathComponent("New"))
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.md"))
        try folder.write("", to: ".git/HEAD.md")
        index = await index.updated(for: [
            WorkspaceFileEvent(path: real + "/b.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Old", flags: [.renamed, .isDirectory]),
            WorkspaceFileEvent(path: real + "/New", flags: [.renamed, .isDirectory]),
            WorkspaceFileEvent(path: real + "/a.md", flags: [.removed]),
            WorkspaceFileEvent(path: real + "/.git/HEAD.md", flags: [.created])
        ])
        #expect(index.files == ["b.md", "New/x.md"])
        #expect(index.folders == ["New"])
        // A dropped event crawls everything again.
        try folder.write("", to: "c.md")
        index = await index.updated(for: [WorkspaceFileEvent(path: real, flags: [.mustRescan])])
        #expect(index.files == ["b.md", "c.md", "New/x.md"])
    }

    /// A case-only rename, of a file or a folder, leaves only the new spelling: on a volume that ignores case, the old
    /// spelling still finds the item.
    @Test
    func aCaseOnlyRenameListsItsItemOnce() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "Notes.md")
        try folder.write("", to: "Trips/Japan.md")
        var index = await WorkspaceFileIndex.crawl(folder.url)
        let real = index.rootRealPath
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Notes.md"), to: folder.url.appendingPathComponent("notes.md"))
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Trips"), to: folder.url.appendingPathComponent("trips"))
        index = await index.updated(for: [
            WorkspaceFileEvent(path: real + "/Notes.md", flags: [.renamed]),
            WorkspaceFileEvent(path: real + "/notes.md", flags: [.renamed]),
            WorkspaceFileEvent(path: real + "/Trips", flags: [.renamed, .isDirectory]),
            WorkspaceFileEvent(path: real + "/trips", flags: [.renamed, .isDirectory])
        ])
        #expect(index.files == ["notes.md", "trips/Japan.md"])
        #expect(index.folders == ["trips"])
        #expect(index == (await WorkspaceFileIndex.crawl(folder.url)))
    }

    /// A folder renamed in case only before its events were read, or one named like Markdown replaced by a file, lists
    /// as a crawl would.
    @Test
    func foldersChangingCaseOrKindListAsACrawlWould() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "Notes.md/x.md")
        var index = await WorkspaceFileIndex.crawl(folder.url)
        let real = index.rootRealPath
        try folder.write("", to: "Fresh/in.md")
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Fresh"), to: folder.url.appendingPathComponent("fresh"))
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Notes.md"))
        try folder.write("", to: "Notes.md")
        // In the order FSEvents reports them, the file inside under the folder's first spelling.
        index = await index.updated(for: [
            WorkspaceFileEvent(path: real + "/Fresh/in.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Fresh", flags: [.created, .renamed, .isDirectory]),
            WorkspaceFileEvent(path: real + "/fresh", flags: [.renamed, .isDirectory]),
            WorkspaceFileEvent(path: real + "/Notes.md", flags: [.removed, .created])
        ])
        #expect(index.files == ["fresh/in.md", "Notes.md"])
        #expect(index.folders == ["fresh"])
        #expect(index == (await WorkspaceFileIndex.crawl(folder.url)))
    }

    /// FSEvents' changes list only what a crawl would: nothing inside a package or a folder hidden by its flag, nothing
    /// hidden by its flag, nothing through a symlinked folder, which the crawl doesn't follow, and no symlink named like
    /// Markdown to a folder or to nothing.
    @Test
    func eventsListOnlyWhatACrawlWould() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("", to: "Real/x.md")
        var index = await WorkspaceFileIndex.crawl(folder.url)
        let real = index.rootRealPath
        try folder.write("", to: "Tool.app/Contents/README.md")
        try folder.write("", to: "Flagged/in.md")
        try folder.write("", to: "flagged.md")
        for path in ["Flagged", "flagged.md"] {
            #expect(chflags(folder.url.appendingPathComponent(path).path, UInt32(UF_HIDDEN)) == 0)
        }
        for (link, destination) in [("Link", "Real"), ("Folder.md", "Real"), ("Gone.md", "Missing.md")] {
            try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent(link).path, withDestinationPath: destination)
        }
        index = await index.updated(for: [
            WorkspaceFileEvent(path: real + "/Tool.app", flags: [.created, .isDirectory]),
            WorkspaceFileEvent(path: real + "/Tool.app/Contents/README.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Flagged", flags: [.created, .isDirectory]),
            WorkspaceFileEvent(path: real + "/Flagged/in.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/flagged.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Link", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Folder.md", flags: [.created]),
            WorkspaceFileEvent(path: real + "/Gone.md", flags: [.created])
        ])
        #expect(index.files == ["Real/x.md"])
        #expect(index.folders == ["Real"])
        #expect(index == (await WorkspaceFileIndex.crawl(folder.url)))
    }

    /// Matches ignore case and accents, and carry the line, a preview around them, and their bytes in the file.
    @Test
    func searchFindsMatchesLineByLine() throws {
        let text = "# Café plans\n\nWe go to the cafe at noon. CAFE again.\r\n\(String(repeating: "x", count: 80)) café end\n"
        let (matches, truncated) = WorkspaceSearcher.matches(of: "cafe", in: text)
        #expect(!truncated)
        #expect(matches.map(\.line) == [0, 2, 2, 3])
        let bytes = Array(text.utf8)
        for match in matches {
            let found = try #require(String(bytes: bytes[match.sourceRange], encoding: .utf8))
            #expect(found.compare("cafe", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame)
            let preview = Array(match.preview.utf16)
            let highlighted = String(decoding: preview[match.highlight], as: UTF16.self)
            #expect(highlighted == found)
        }
        #expect(matches[0].preview == "# Café plans")
        #expect(matches[3].preview.hasPrefix("…") && matches[3].preview.hasSuffix("café end"))
        let (capped, isTruncated) = WorkspaceSearcher.matches(of: "cafe", in: text, limit: 2)
        #expect(capped.count == 2 && isTruncated)
        // A lone combining accent folds to nothing: the search ends rather than matching nothing forever.
        #expect(WorkspaceSearcher.matches(of: "\u{301}", in: "café\n").matches.count <= 1)
    }

    /// A search streams each file with matches, in the order asked, and skips files it can't read as text.
    @Test
    func searchStreamsFilesInOrder() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("Nothing here.\n", to: "a.md")
        try folder.write("A plan.\n", to: "b.md")
        try folder.write("Plan B.\nAnother plan.\n", to: "Trips/c.md")
        try Data([0x50, 0x6C, 0x61, 0x6E, 0x00]).write(to: folder.url.appendingPathComponent("binary.md"))
        // A device named like Markdown is never read: it would never end.
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("zero.md").path, withDestinationPath: "/dev/zero")
        var results: [WorkspaceSearchResult] = []
        for await result in WorkspaceSearcher.search("plan", in: ["a.md", "binary.md", "zero.md", "b.md", "Trips/c.md"], root: folder.url) {
            results.append(result)
        }
        #expect(results.map(\.path) == ["b.md", "Trips/c.md"])
        #expect(results.last?.matches.map(\.line) == [0, 1])
    }
}
