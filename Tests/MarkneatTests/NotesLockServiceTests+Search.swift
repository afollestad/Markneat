import Foundation
@testable import MarkneatAppCore
@testable import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

extension NotesLockServiceTests {
    /// In a folder of the person's own, which sync says nothing of. `renamed`: elsewhere too, since the search.
    @Test(arguments: [false, true])
    func anOpenNoteLockedElsewhereLosesItsSearchMatches(renamed: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        var url = try folder.write("PIN 1234\n", to: "Secret.md")
        try folder.write("Call 1234\n", to: "Other.md")
        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        let key = try #require(app.services.notes.key)
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        window.searchQuery = "1234"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.count == 2 && !window.isSearching }

        if renamed {
            let new = folder.url.appendingPathComponent("Renamed.md")
            try CoordinatedFiles.move(url, to: new)
            try await waitUntil { window.openFile == "Renamed.md" }
            url = new
        }
        try await FileWork.onQueue { [url] in try MarkdownFileStore.lock(url, with: key) }
        await session.checkDisk()
        try await waitUntil { window.searchResults.map(\.path) == ["Other.md"] }
        await window.deactivate()
    }

    /// Its match is found again under its new name, though no event told of it yet (not `heard`).
    @Test(arguments: [false, true])
    func aNoteRenamedSinceASearchKeepsItsMatchAsAnotherLocks(heard: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trip = try folder.write("Call 1234\n", to: "Trip.md")
        let secret = try folder.write("PIN 1234\n", to: "Secret.md")
        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        window.searchQuery = "1234"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.count == 2 && !window.isSearching }

        try CoordinatedFiles.move(trip, to: folder.url.appendingPathComponent("Journey.md"))
        if heard {
            let real = FileTreeLister.realPath(of: folder.url)
            window.filesChanged(["/Trip.md", "/Journey.md"].map { WorkspaceFileEvent(path: real + $0, flags: .renamed) })
            try await waitUntil { window.fileIndex?.files.contains("Journey.md") == true }
        }
        try await app.services.notes.lock(secret, in: folder.url)
        try await waitUntil { window.isSearching }
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.map(\.path) == ["Journey.md"] }
        await window.deactivate()
    }

    @Test
    func openingANoteLockedAllAlongLeavesASearchAlone() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let secret = try folder.write("PIN 1234\n", to: "Secret.md")
        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        try await app.services.notes.lock(secret, in: folder.url)
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        window.searchQuery = "1234"
        let search = try #require(window.searching)
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        await window.services.summaries.flush()
        #expect(!search.isCancelled)
        await window.deactivate()
    }

    @Test
    func aNoteLockedElsewhereLosesItsSearchMatchesThoughNotOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = try folder.write("PIN 1234\n", to: "Secret.md")
        try folder.write("Call 1234\n", to: "Other.md")
        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        let key = try #require(app.services.notes.key)
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        window.searchQuery = "1234"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.count == 2 && !window.isSearching }

        try await FileWork.onQueue { try MarkdownFileStore.lock(url, with: key) }
        let real = FileTreeLister.realPath(of: folder.url)
        window.filesChanged(["/Secret.md", "/Other.md"].map { WorkspaceFileEvent(path: real + $0, flags: .modified) })
        try await waitUntil { window.searchResults.map(\.path) == ["Other.md"] }
        #expect(!window.isSearching)
        await window.deactivate()
    }
}
