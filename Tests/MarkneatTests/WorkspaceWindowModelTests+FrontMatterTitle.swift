import Foundation
import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The window takes its title from the open note's front matter `title`, else the file's name.
extension WorkspaceWindowModelTests {
    private static let kyoto = "---\ntitle: Kyoto in November\ntags: [travel]\n---\n\nBody text.\n"

    private func openKyoto(_ app: TestApp, sourceMode: Bool) async throws -> (WorkspaceWindowModel, DocumentSession) {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data(Self.kyoto.utf8).write(to: notes.appendingPathComponent("Kyoto.md"))
        let window = await app.window(.internal(.notes), sourceMode: sourceMode)
        await window.open("Kyoto.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready && window.title == "Kyoto in November" }
        return (window, session)
    }

    /// Runs `change`, then advances past `pauses` of the front matter's waits for typing to pause.
    func settle(_ app: TestApp, pauses: Int = 1, _ change: () async -> Void) async {
        let clock = app.clock
        await change()
        for _ in 0..<pauses {
            let deadline = clock.now.advanced(by: OpenDocument.frontMatterDelay)
            let paused = Task { await clock.waitForSleep(until: deadline) }
            let limit = Task {
                try await Task.sleep(for: .seconds(10))
                paused.cancel()
            }
            await paused.value
            limit.cancel()
            guard !paused.isCancelled else {
                Issue.record("The title didn't wait for typing to pause")
                return
            }
            clock.advance(by: OpenDocument.frontMatterDelay)
        }
    }

    @Test
    func aLockedNotesTitleIsNotShown() async throws {
        let keys = NoteKeyring()
        let app = TestApp(storage: FileSystemDocumentStorage(keys: keys))
        defer { app.cleanUp() }
        let (window, session) = try await openKyoto(app, sourceMode: false)
        let url = session.url
        let key = try await NoteKey.derive(from: "password", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(url, with: key) }
        await session.checkDisk()
        #expect(session.phase == .locked)
        try await waitUntil { window.title == "Kyoto.md" }

        keys.add(key)
        await session.checkDisk()
        try await waitUntil { window.title == "Kyoto in November" }
        await window.deactivate()
    }

    @Test
    func theWindowFollowsTheFrontMattersTitle() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, session) = try await openKyoto(app, sourceMode: false)
        let title = try #require(session.document?.frontMatterFields()?.fields.first { $0.key == "title" })

        for (value, shown) in [("Kyoto in Autumn", "Kyoto in Autumn"), (" ", "Kyoto.md"), ("Kyoto", "Kyoto")] {
            await settle(app) { session.edit { $0.editFrontMatter(.setValue(title.id, value: value)) } }
            try await waitUntil { window.title == shown }
        }
        await settle(app) { session.edit { $0.editFrontMatter(.removeField(title.id)) } }
        try await waitUntil { window.title == "Kyoto.md" }
        await window.deactivate()
    }

    @Test
    func sourceTypingRetitlesTheWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await openKyoto(app, sourceMode: true)
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        await settle(app) {
            document.editor.load(Self.kyoto.replacingOccurrences(of: "November", with: "Spring"))
            document.editor.onTextChange?()
            await document.commitPendingText()
        }
        try await waitUntil { window.title == "Kyoto in Spring" }
        await window.deactivate()
    }

    /// As Edit YAML commits each keystroke.
    @Test
    func theTitleIsReadOnceTypingPauses() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, session) = try await openKyoto(app, sourceMode: false)
        let changes = ObservedChanges { _ = window.title }

        // Typing goes on through the first pause.
        await settle(app, pauses: 2) {
            for (title, line) in [("Kyoto in November", "a"), ("\"Kyoto", "au: x"), ("\"Kyoto in Autumn\"", "au: x")] {
                session.edit { $0.replaceContent(at: 0, with: .text("---\ntitle: \(title)\n\(line)\n---")) }
                await Task.yield()
            }
        }
        try await waitUntil { window.title == "Kyoto in Autumn" }
        #expect(changes.count == 1)
        await window.deactivate()
    }

    @Test
    func aTitleThatWontReadShowsTheFileName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, session) = try await openKyoto(app, sourceMode: false)

        await settle(app) {
            try? "---\ntitle: Kyoto: Day 1\n---\n\nBody text.\n".write(to: session.url, atomically: true, encoding: .utf8)
            await session.checkDisk()
        }
        try await waitUntil { window.title == "Kyoto.md" }
        #expect(session.document?.frontMatterFields()?.fields.first?.value == .fixed("Kyoto: Day 1"))
        await window.deactivate()
    }
}
