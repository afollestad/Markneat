import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

extension WorkspaceWindowModelTests {
    @Test
    func aFolderWorkspacesNoteIsSavedAndOffersWhyItCantBeSharedWithPeople() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try Data("# Trip\n".utf8).write(to: folder.url.appendingPathComponent("Trip.md"))
        let window = await app.window(.folder(at: folder.url))
        await window.open("Trip.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded && document.session?.phase == .ready }
        document.editor.load("# Trip\n\nTyped.\n")
        document.editor.onTextChange?()

        await window.shareOpenFile()

        #expect(try contents(of: folder.url.appendingPathComponent("Trip.md")) == "# Trip\n\nTyped.\n")
        let picker = try #require(app.system.sharingPickers.first)
        let reason = "Only notes in iCloud workspaces can be shared with people. Move this note into one to share it."
        #expect(picker.extras == [.unavailable(reason), .exportPDF, .exportHTML])
        let item = try await picker.item.loadItem(forTypeIdentifier: "public.file-url")
        let shared = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        #expect(shared?.standardizedFileURL == folder.url.appendingPathComponent("Trip.md").standardizedFileURL)

        picker.chose(.unavailable(reason))
        #expect(window.error?.title == "Can't Share with People")
        #expect(window.error?.message == reason)
        await window.deactivate()
    }

    @Test
    func theShareSheetsExportsExportTheOpenNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        await window.shareOpenFile()
        let picker = try #require(app.system.sharingPickers.first)
        let pdf = folder.url.appendingPathComponent("Trip.pdf")
        app.system.exportDestination = pdf
        picker.chose(.exportPDF)

        // Printing, observed, ends after the PDF is written.
        try await waitUntil { !window.isPrinting && FileManager.default.fileExists(atPath: pdf.path) }
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aNoteIsSharedWithTheNotesWhoseEditsWontSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        var held = await window.sharingDocuments()
        #expect(try contents(of: try #require(window.openFileURL)) == "# Typed\n")
        #expect(held.unsavedNotes.isEmpty)
        #expect(held.rewrites === app.services.sessions.rewrites)

        let session = try #require(document.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Typed more\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }
        held = await window.sharingDocuments()
        #expect(held.unsavedNotes == [session.url])
        await window.deactivate()
    }

    @Test
    func aNoteStillLoadingOffersNoExports() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Trip.md")
        try Data("# Trip\n".utf8).write(to: note)
        let window = await app.window(.folder(at: folder.url))
        let hold = HeldReads(of: note)
        defer { hold.stop() }
        let opening = Task { await window.open("Trip.md") }
        try await waitUntil { hold.state.holding == 1 }
        #expect(window.openFile == "Trip.md")

        await window.shareOpenFile()

        #expect(app.system.sharingPickers.first?.extras.count == 1)
        hold.letGo()
        await opening.value
        await window.deactivate()
    }

    @Test
    func nothingOpenSharesNothing() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        await window.shareOpenFile()

        #expect(app.system.sharingPickers.isEmpty)
        await window.deactivate()
    }
}
