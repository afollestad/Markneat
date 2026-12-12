import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatEditor

/// Source mode's text for edits the rendered view made that aren't saved yet: ⌘/ writes them out off the main actor
/// before source mode shows (`OpenDocument.prepareText()`).
extension WorkspaceWindowModelTests {
    /// ⌘/ shows the rendered view's unsaved edits written out, leaving the file to its autosave, and maps the caret
    /// through them. Source mode going lets go of what it wrote out: shown again, it writes the edits out afresh, or
    /// once they're saved shows the file's own text, which it keeps across switches.
    @Test
    func switchingToSourceWritesOutTheRenderedViewsEdits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        let file = try contents(of: session.url)
        document.renderedEditor.documentGeneration = session.contentGeneration
        let edited = document.renderedEditor.commit?({ $0.replaceContent(at: 0, with: .inline(InlineContent(text: "Changed"))) }, { true })
        #expect(edited != nil)

        await window.toggleSource()
        #expect(window.showsSource)
        #expect(document.editor.currentText().hasPrefix("# Changed\n"))
        #expect(try contents(of: session.url) == file)
        #expect(session.hasUnsavedChanges)
        #expect(document.sourceLocation(of: DocumentPosition(index: 0, offset: 2)) == 4)
        #expect(document.renderedCaret(forSourceLocation: 4) == DocumentPosition(index: 0, offset: 2))
        #expect(document.textLoads == 1)

        await window.toggleSource()
        #expect(document.sourceLocation(of: DocumentPosition(index: 0, offset: 2)) == nil)
        await window.toggleSource()
        #expect(document.textLoads == 2)
        #expect(document.editor.currentText().hasPrefix("# Changed\n"))

        await window.toggleSource()
        await session.save()
        await window.toggleSource()
        #expect(document.textLoads == 3)
        #expect(try contents(of: session.url) == document.editor.currentText())
        await window.toggleSource()
        await window.toggleSource()
        #expect(document.textLoads == 3)
        #expect(document.sourceLocation(of: DocumentPosition(index: 0, offset: 2)) == 4)
        await window.deactivate()
    }

    /// An edit landing while ⌘/ writes the edits out is written out too, before source mode shows.
    @Test
    func anEditLandingWhileTheEditsAreWrittenOutShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }

        let switching = Task { await window.toggleSource() }
        let editing = Task { session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine, then more\n")) } }
        await switching.value
        await editing.value
        #expect(window.showsSource)
        #expect(document.editor.currentText() == "# Mine, then more\n")

        // Typed into, source mode commits the session's own document, which it keeps as it goes and comes back.
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()
        await window.toggleSource()
        let loads = document.textLoads
        await window.toggleSource()
        #expect(document.textLoads == loads)
        #expect(document.renderedCaret(forSourceLocation: 3) == DocumentPosition(index: 0, offset: 1))
        await window.deactivate()
    }

    /// Edits waiting on a conflict's choice are written out for source mode too, leaving the file and the conflict as
    /// they were.
    @Test
    func switchingToSourceOverAConflictShowsTheEdits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n\nMore.\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        await window.toggleSource()
        #expect(window.showsSource)
        #expect(document.editor.currentText() == "# Mine\n\nMore.\n")
        #expect(try contents(of: session.url) == "# Theirs\n")
        #expect(session.hasConflict)
        #expect(document.renderedCaret(forSourceLocation: 10) == DocumentPosition(index: 1, offset: 2))
        await window.deactivate()
    }

    /// Text written out ahead of an edit that landed since isn't what source mode loads: it shows the edit.
    @Test
    func textWrittenOutBeforeAnEditIsPassedOver() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }

        await document.prepareText()
        #expect(!document.textNeedsPreparing)
        #expect(document.preparedSource?.source.text == "# Mine\n")
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine, then more\n")) }
        #expect(document.textNeedsPreparing)
        document.needsText = true
        #expect(document.editor.currentText() == "# Mine, then more\n")
        await window.deactivate()
    }

    /// Text written out ahead for the session's document is what source mode loads, and the document the caret maps
    /// through, rather than writing it out again on the main actor.
    @Test
    func textWrittenOutAheadIsWhatSourceModeLoads() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }

        await document.prepareText()
        let prepared = try #require(document.preparedSource?.source.document)
        document.needsText = true
        #expect(document.editor.currentText() == "# Mine\n")
        #expect(document.sourceBaseline?.leaves.isIdentical(to: prepared.leaves) == true)
        #expect(document.preparedSource == nil)
        await window.deactivate()
    }

    /// A second ⌘/ while the first writes the edits out takes it back: the window stays in the rendered view, loading no
    /// text and keeping none written out.
    @Test
    func switchingBackWhileTheEditsAreWrittenOutStaysRendered() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }

        let first = Task { await window.toggleSource() }
        let second = Task { await window.toggleSource() }
        await first.value
        await second.value
        #expect(!window.showsSource)
        #expect(!document.isTextLoaded)
        #expect(document.preparedSource == nil)
        await window.deactivate()
    }
}
