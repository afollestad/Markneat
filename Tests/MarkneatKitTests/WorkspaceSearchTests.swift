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
