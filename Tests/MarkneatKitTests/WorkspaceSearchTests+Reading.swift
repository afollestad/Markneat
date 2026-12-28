import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// How workspace search reads files, and where a match falls once its file has changed.
extension WorkspaceSearchTests {
    /// A search reads off Swift's shared threads: reads stuck on a slow volume, even each search's one, never hold all
    /// of them, where the app's other work off the main actor would wait behind.
    @Test
    func stuckReadsHoldNoSharedThread() async {
        let count = ProcessInfo.processInfo.activeProcessorCount + 2
        let stuck = DispatchSemaphore(value: 0)
        let reading = DispatchGroup()
        for _ in 0..<count {
            reading.enter()
        }
        let searches = (0..<count).map { _ in
            let results = WorkspaceSearcher.search("plan", in: ["a.md"], root: URL(fileURLWithPath: "/"), reading: { _ in
                reading.leave()
                // Bounded, so reads holding every shared thread free them again, and the test fails rather than hangs.
                _ = stuck.wait(timeout: .now() + 10)
                return nil
            })
            return Task {
                for await _ in results {}
            }
        }
        // Waited for off Swift's threads, which the reads may all hold.
        let allStuck = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: reading.wait(timeout: .now() + 2) == .success)
            }
        }
        #expect(allStuck)
        #expect(await Task.detached { true }.value)
        (0..<count).forEach { _ in stuck.signal() }
        for search in searches {
            await search.value
        }
    }

    /// A file a cloud provider evicted holds no data here, so reading it would download it: search leaves it, as it
    /// leaves anything but an ordinary file of a size it reads.
    @Test
    func searchReadsOnlyOrdinaryFilesHeldHere() {
        var info = stat()
        info.st_mode = S_IFREG
        info.st_size = 100
        #expect(WorkspaceSearcher.isReadable(info))
        info.st_flags = UInt32(SF_DATALESS)
        #expect(!WorkspaceSearcher.isReadable(info))
        info.st_flags = 0
        info.st_size = off_t(WorkspaceSearcher.maxFileSize + 1)
        #expect(!WorkspaceSearcher.isReadable(info))
        info.st_size = 100
        info.st_mode = S_IFDIR
        #expect(!WorkspaceSearcher.isReadable(info))
    }

    /// A match found in a file as it was falls where its text is now: in place while its line reads the same, otherwise
    /// on the line that does, or at the query's nearest place, and nowhere once the query is gone.
    @Test
    func aMatchFollowsItsTextThroughEdits() throws {
        let text = "# Plans\n\nA café plan.\nAnother plan.\n"
        let matches = WorkspaceSearcher.matches(of: "plan", in: text).matches
        #expect(WorkspaceSearcher.relocated(matches[1], query: "plan", in: text) == matches[1].sourceRange)

        let edited = "Above.\n" + text.replacingOccurrences(of: "A café plan.", with: "A café PLAN, and a plan.")
        let moved = try #require(WorkspaceSearcher.relocated(matches[1], query: "plan", in: edited))
        let bytes = Array(edited.utf8)
        #expect(String(bytes: bytes[..<moved.lowerBound], encoding: .utf8) == "Above.\n# Plans\n\nA café ")
        #expect(String(bytes: bytes[moved], encoding: .utf8) == "PLAN")
        #expect(WorkspaceSearcher.relocated(matches[1], query: "plan", in: "Nothing.\n") == nil)

        // A line taken out or added above lands on the match's own line, not on the copy now at its old place.
        let list = "- TODO a\n- TODO b\n- TODO cc\n- TODO d\n"
        let todos = WorkspaceSearcher.matches(of: "todo", in: list).matches
        #expect(WorkspaceSearcher.relocated(todos[1], query: "todo", in: "- TODO b\n- TODO cc\n- TODO d\n") == 2..<6)
        let above = "Intro.\n- TODO a\n- TODO b\n- ".utf8.count
        #expect(WorkspaceSearcher.relocated(todos[2], query: "todo", in: "Intro.\n" + list) == above..<(above + 4))
        // Lines reading alike, or none reading as before, go by order: lines added above moved them all.
        let code = "func a() {\n    return nil\n}\nfunc b() {\n    return nil\n}\nfunc c() {\n    return nil\n}\n"
        let returns = WorkspaceSearcher.matches(of: "return", in: code).matches
        let added = "// One\n// Two\n// Three\n" + code
        let third = try #require(WorkspaceSearcher.relocated(returns[2], query: "return", in: added))
        #expect(WorkspaceSearcher.matches(of: "return", in: added).matches.firstIndex { $0.sourceRange == third } == 2)
        let numbered = "1. TODO fly\n2. TODO pack\n3. TODO water\n"
        let items = WorkspaceSearcher.matches(of: "todo", in: numbered).matches
        let renumbered = "1. Start\n2. TODO fly\n3. TODO pack\n4. TODO water\n"
        let pack = try #require(WorkspaceSearcher.relocated(items[1], query: "todo", in: renumbered))
        #expect(String(bytes: Array(renumbered.utf8)[pack.lowerBound..<(pack.upperBound + 5)], encoding: .utf8) == "TODO pack")
    }

    /// A match in a table row selects its text in the cell, and one in a link's destination, which doesn't show, the
    /// link's text.
    @Test
    func aMatchInARowOrALinksDestinationSelectsWhatShowsIt() async throws {
        let text = "| Name | Notes |\n| --- | --- |\n| Plan | the [plan doc](https://example.com/plan) |\n"
        let document = MarkdownParser.parse(SourceBuffer(text))
        let matches = WorkspaceSearcher.matches(of: "plan", in: text).matches
        #expect(matches.count == 3)
        let cell = try #require(await WorkspaceSearcher.place(of: matches[0], query: "plan", in: document, isEdited: false))
        #expect(cell.start == DocumentPosition(index: 2, offset: 0) && cell.end == DocumentPosition(index: 2, offset: 4))
        let link = try #require(await WorkspaceSearcher.place(of: matches[2], query: "plan", in: document, isEdited: false))
        #expect(link.start == DocumentPosition(index: 2, offset: 9) && link.end == DocumentPosition(index: 2, offset: 17))
    }

    /// In a document with edits not yet saved, a match found on disk is placed by the document's text as it is now.
    @Test
    func aMatchIsPlacedInADocumentAsEdited() async throws {
        let text = "# Plans\n\nA café plan.\n"
        let match = WorkspaceSearcher.matches(of: "plan", in: text).matches[1]
        var document = MarkdownParser.parse(SourceBuffer(text))
        let replaced = document.replaceText(in: 0..<0, ofLeaf: 0, with: "Our ")
        #expect(replaced)
        let place = try #require(await WorkspaceSearcher.place(of: match, query: "plan", in: document, isEdited: true))
        #expect(place.start == DocumentPosition(index: 1, offset: 7) && place.end == DocumentPosition(index: 1, offset: 11))
        let unedited = try #require(
            await WorkspaceSearcher.place(of: match, query: "plan", in: MarkdownParser.parse(SourceBuffer(text)), isEdited: false)
        )
        #expect(unedited.start == place.start && unedited.end == place.end)
    }

    @Test
    func aLockOutdatesItsNotesResultsUnderEveryName() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let secret = try folder.write("PIN\n", to: "Trips/Secret.md")
        let other = try folder.write("Call\n", to: "Other.md")
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("Link.md"), withDestinationURL: secret)
        try MarkdownFileStore.lock(secret, with: .unstretched(salt: 1))
        let results = ["Trips/Secret.md", "Other.md", "Link.md", "Renamed since.md"]
        let outdated = await WorkspaceSearcher.outdated(among: results, in: folder.url)
        #expect(outdated == .init(locked: ["Trips/Secret.md", "Link.md"], gone: ["Renamed since.md"]))

        let real = FileTreeLister.realPath(of: folder.url)
        func told(_ path: String, _ flags: WorkspaceFileEvent.Flags = .modified) async -> Set<String> {
            await WorkspaceSearcher.outdated(among: results, after: [WorkspaceFileEvent(path: real + path, flags: flags)], in: folder.url)
                .locked
        }
        #expect(await told("/Trips/Secret.md") == ["Trips/Secret.md"])
        #expect(await told("/Trips", .renamed) == ["Trips/Secret.md"])
        #expect(await told("/" + other.lastPathComponent).isEmpty)
        #expect(await told("", .mustRescan) == ["Trips/Secret.md", "Link.md"])
        // An app may take it away for a moment to save it.
        let away = [WorkspaceFileEvent(path: real + "/Renamed since.md", flags: .removed)]
        #expect(await WorkspaceSearcher.outdated(among: results, after: away, in: folder.url) == .init())
    }

    /// The system alone marks a file as not held here.
    @Test
    func aFileTakenOffThisDeviceOutdatesItsResultsUnread() {
        var info = stat()
        info.st_mode = S_IFREG
        #expect(!WorkspaceSearcher.isTakenBack(info, isLocked: false))
        #expect(WorkspaceSearcher.isTakenBack(info, isLocked: true))
        info.st_flags = UInt32(SF_DATALESS)
        var isRead = false
        let read = { () -> Bool in
            isRead = true
            return false
        }
        // `#expect` would read the argument itself.
        let isTakenBack = WorkspaceSearcher.isTakenBack(info, isLocked: read())
        #expect(isTakenBack && !isRead)
    }
}
