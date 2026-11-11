import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

@MainActor
struct AppLifecycleTests {
    /// A closed window's conflict asks to keep the version, and keeping it saves it.
    @Test
    func orphanedConflictCanKeepItsVersion() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let session = try await orphan(in: app) { session, url in
            session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
            try coordinatedWrite("# Theirs\n", to: url)
            try await waitUntil { session.hasConflict }
        }
        app.system.orphanAnswers = [true]

        await app.services.lifecycle.resolveOrphaned(session)
        #expect(app.system.orphanSituations == [.conflict])
        #expect(try contents(of: session.url) == "# Mine\n")
        #expect(app.services.sessions.sessions.isEmpty)
    }

    /// A read-only file offers no way to save, so its edits go.
    @Test
    func orphanedReadOnlyEditsAreDiscarded() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let session = try await orphan(in: app) { session, url in
            session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
            await session.checkDisk()
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: session.url.path) }
        // Even an answer to save can't: the prompt is asked once, and the edits go.
        app.system.orphanAnswers = [true, true]

        await app.services.lifecycle.resolveOrphaned(session)
        #expect(app.system.orphanSituations == [.readOnly])
        #expect(app.services.sessions.sessions.isEmpty)
    }

    @Test
    func quittingSavesTypingAndAsksAboutWhatWontSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        #expect(await app.services.lifecycle.prepareToQuit())
        #expect(try contents(of: try #require(window.openFileURL)) == "# Typed\n")

        let session = try #require(document.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Typed more\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }
        app.system.answersQuitAnyway = false
        #expect(await !app.services.lifecycle.prepareToQuit())
        await window.discardUnsavedEdits(then: nil)
        await window.deactivate()
    }

    /// Opens Welcome in a window, sets up unsaved edits that won't save, and closes the window over them.
    private func orphan(
        in app: TestApp,
        _ setUp: (DocumentSession, URL) async throws -> Void
    ) async throws -> DocumentSession {
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        try await setUp(session, session.url)
        await window.deactivate()
        #expect(app.services.sessions.owner(of: session) == app.services.appOwner)
        return session
    }
}
