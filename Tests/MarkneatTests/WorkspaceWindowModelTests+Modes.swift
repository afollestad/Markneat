import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// The rendered view and source mode (View ▸ Show Source, ⌘/).
extension WorkspaceWindowModelTests {
    /// Only source mode needs the file as one string; the rendered view never decodes it.
    @Test
    func renderedModeLoadsNoTextUntilSourceModeShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        #expect(!window.isShowingSource)
        #expect(!document.isTextLoaded)

        await window.toggleSource()
        #expect(window.isShowingSource)
        #expect(document.isTextLoaded)
        #expect(document.editor.currentText().hasPrefix("# Welcome"))
        await window.deactivate()
    }

    /// Leaving source mode commits what was typed, so the rendered view shows it; the window remembers its mode.
    @Test
    func switchingToRenderedCommitsTypingAndIsRemembered() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed just now\n")
        document.editor.onTextChange?()

        await window.toggleSource()
        #expect(!window.isShowingSource)
        #expect(!session.hasUncommittedEdits)
        let committed = try #require(session.document)
        let content = LeafContentReader.content(of: try #require(committed.leaves.first), in: committed)
        #expect(content == .inline(InlineParser.parse(Array("Typed just now".utf8), references: ReferenceTable())))
        #expect(!app.services.workspaceState.state(for: .internal(.notes)).showsSource)
        await window.deactivate()
    }

    /// ⌘N shows the new file in source mode, ready for its first line, without changing the window's mode: the next
    /// file opens rendered, and switching the new one goes to rendered too.
    @Test
    func aNewFileShowsInSourceModeOnItsOwn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.newFile()
        #expect(window.isShowingSource)
        #expect(!window.showsSource)
        #expect(!app.services.workspaceState.state(for: .internal(.notes)).showsSource)

        await window.open("Welcome.md")
        #expect(!window.isShowingSource)
        await window.open("Untitled.md")
        #expect(!window.isShowingSource)
        await window.newFile()
        await window.toggleSource()
        #expect(!window.isShowingSource)
        await window.deactivate()
    }
}
