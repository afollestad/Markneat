import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

extension WorkspaceWindowModelTests {
    @Test
    func keptCopiesCanBeShownOrDismissed() async throws {
        let app = TestApp(conflictVersions: EditedOnPhone(note: "A.md"))
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("# A\n", to: "Trips/A.md")
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("Trips/A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { !session.keptCopies.isEmpty }

        window.showKeptCopy()
        try await waitUntil { window.openFile == "Trips/A (Conflict from iPhone).md" }

        await window.open("Trips/A.md")
        let reopened = try #require(window.document?.session)
        try await waitUntil { !reopened.keptCopies.isEmpty }
        window.dismissKeptCopies()
        #expect(reopened.keptCopies.isEmpty)
        #expect(window.openFile == "Trips/A.md")
        await window.deactivate()
    }

    @Test
    func aKeptCopyIsShownOnceItsFolderIsRenamed() async throws {
        let app = TestApp(conflictVersions: EditedOnPhone(note: "A.md"))
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("# A\n", to: "Trips/A.md")
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("Trips/A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { !session.keptCopies.isEmpty }
        window.beginRename("Trips")
        await window.endRename("Trips", to: "Travel")
        try await waitUntil { window.openFile == "Travel/A.md" }

        window.showKeptCopy()
        try await waitUntil { window.openFile == "Travel/A (Conflict from iPhone).md" }
        await window.deactivate()
    }

    @Test
    func aKeptCopyIsShownOnceItsNoteIsMoved() async throws {
        let app = TestApp(conflictVersions: EditedOnPhone(note: "Trips/A.md"))
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("# A\n", to: "Trips/A.md")
        try folder.write("# B\n", to: "Other/B.md")
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("Trips/A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { !session.keptCopies.isEmpty }
        await window.transfer("Trips/A.md", into: "Other", copying: false)
        try await waitUntil { window.openFile == "Other/A.md" }

        window.showKeptCopy()
        try await waitUntil { window.openFile == "Trips/A (Conflict from iPhone).md" }
        await window.deactivate()
    }

    @Test
    func aKeptCopyInALinkedFolderIsShown() async throws {
        let app = TestApp(conflictVersions: EditedOnPhone(note: "A.md"))
        defer { app.cleanUp() }
        let (folder, elsewhere) = (try TemporaryFolder(), try TemporaryFolder())
        defer {
            folder.cleanUp()
            elsewhere.cleanUp()
        }
        try elsewhere.write("# A\n", to: "A.md")
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("Linked"), withDestinationURL: elsewhere.url)
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("Linked/A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { !session.keptCopies.isEmpty }

        window.showKeptCopy()
        try await waitUntil { window.openFile == "Linked/A (Conflict from iPhone).md" }
        await window.deactivate()
    }

    @Test
    func showingACopyPassesOverOnesThatAreGone() async throws {
        let app = TestApp(conflictVersions: EditedOnPhone(note: "A.md", texts: ["# One\n", "# Two\n"]))
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("# A\n", to: "A.md")
        let window = await app.window(.folder(FolderLocation(url: folder.url)))
        await window.open("A.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.keptCopies.count == 2 }
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("A (Conflict from iPhone).md"))

        window.showKeptCopy()
        try await waitUntil { window.openFile == "A (Conflict from iPhone) 2.md" }

        await window.open("A.md")
        let reopened = try #require(window.document?.session)
        try await waitUntil { reopened.keptCopies.count == 2 }
        for copy in reopened.keptCopies {
            try FileManager.default.removeItem(at: copy)
        }
        window.showKeptCopy()
        #expect(reopened.keptCopies.isEmpty)
        await window.deactivate()
    }
}

/// A note with edits from an iPhone that come back each time it opens, as before iCloud Drive hears they're resolved.
private struct EditedOnPhone: ConflictVersionSource {
    struct Version: ConflictVersion {
        let deviceName: String? = "iPhone"
        let text: String

        func contents() -> Data {
            Data(text.utf8)
        }

        func resolve(for url: URL, presenter: any NSFilePresenter) {}
    }

    let note: String
    var texts = ["# Theirs\n"]

    func unresolved(of url: URL) -> [any ConflictVersion] {
        url.path.hasSuffix("/" + note) ? texts.map(Version.init) : []
    }
}
