import AppKit
import Foundation
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatEditor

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
        #expect(!window.showsSource)
        #expect(!document.isTextLoaded)

        await window.toggleSource()
        #expect(window.showsSource)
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
        #expect(!window.showsSource)
        #expect(!session.hasUncommittedEdits)
        let committed = try #require(session.document)
        let content = LeafContentReader.content(of: try #require(committed.leaves.first), in: committed)
        #expect(content == .inline(InlineParser.parse(Array("Typed just now".utf8), references: ReferenceTable())))
        #expect(!app.services.workspaceState.state(for: .internal(.notes)).showsSource)
        await window.deactivate()
    }

    /// ⌘N opens the new file in the window's mode, and in the rendered view it takes its name from its first line as
    /// that's typed, as in source mode.
    @Test
    func aNewFileTakesItsNameFromTheRenderedView() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.newFile()
        #expect(!window.showsSource)
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }

        let heading = LeafKind.heading(level: 1, style: .atx(closed: false))
        // As the view does once it shows the document; without a window here, it never mounts.
        document.renderedEditor.documentGeneration = session.contentGeneration
        let committed = document.renderedEditor.commit?({ model in
            model.insert([(kind: heading, content: .inline(InlineContent(text: "Trip Plans")))], at: 0, containers: .root)
        }, true)
        #expect(committed?.leaves.count == 1)
        await window.autoName()
        #expect(window.openFile == "Trip Plans.md")
        await window.deactivate()
    }

    /// The empty paragraph the rendered view makes for the caret in a new, empty file (or at another file's end) is no
    /// change to the file: the window isn't marked edited, and nothing is written; what's typed there then is.
    @Test
    func theParagraphMadeForTheCaretLeavesTheFileUnedited() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.newFile()
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        document.renderedEditor.documentGeneration = session.contentGeneration
        let made = document.renderedEditor.commit?({ model in
            model.insert([(kind: .paragraph, content: .inline(.empty))], at: 0, containers: .root)
        }, false)
        #expect(made?.leaves.count == 1)
        #expect(!session.hasUnsavedChanges)

        let typed = document.renderedEditor.commit?({ $0.replaceContent(at: 0, with: .inline(InlineContent(text: "Typed"))) }, true)
        #expect(typed != nil)
        #expect(session.hasUnsavedChanges)
        await window.deactivate()
    }

    /// A caret in the paragraph the rendered view made at the end for it, which the file holds nothing of, goes to the end
    /// of source mode's text, rather than leaving the keyboard nowhere.
    @Test
    func aCaretInTheParagraphMadeAtTheEndGoesToTheTextsEnd() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        document.renderedEditor.documentGeneration = session.contentGeneration
        let end = try #require(session.document).leaves.count
        let made = document.renderedEditor.commit?({ model in
            model.insert([(kind: .paragraph, content: .inline(.empty))], at: end, containers: .root)
        }, false)
        #expect(made != nil)

        await window.toggleSource()
        #expect(document.sourceLocation(of: DocumentPosition(index: end, offset: 0)) == document.editor.currentText().utf16.count)
        await window.deactivate()
    }

    /// The caret keeps its block between modes, and its place in the block's text past the line's markers.
    @Test
    func theCaretMapsBetweenModes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let markdown = "Intro line.\n\n## Packing list\n\n- [ ] Rain jacket\n\nCafé *crème* brûlée.\n\n```\nlet x = 1\n```\n"
        try Data(markdown.utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let text = document.editor.currentText() as NSString

        let packing = text.range(of: "list").location
        #expect(document.renderedCaret(forSourceLocation: packing) == DocumentPosition(index: 1, offset: 8))
        #expect(document.sourceLocation(of: DocumentPosition(index: 1, offset: 8)) == packing)
        let jacket = text.range(of: "jacket").location
        #expect(document.renderedCaret(forSourceLocation: jacket) == DocumentPosition(index: 2, offset: 5))
        #expect(document.sourceLocation(of: DocumentPosition(index: 2, offset: 5)) == jacket)
        // Past characters that take more than one byte, and inside emphasis.
        let brulee = text.range(of: "brûlée").location
        #expect(document.renderedCaret(forSourceLocation: brulee) == DocumentPosition(index: 3, offset: 11))
        #expect(document.sourceLocation(of: DocumentPosition(index: 3, offset: 11)) == brulee)
        let creme = text.range(of: "rème").location
        #expect(document.renderedCaret(forSourceLocation: creme) == DocumentPosition(index: 3, offset: 6))
        // A code block's text starts after its fence.
        let code = text.range(of: "x = 1").location
        #expect(document.renderedCaret(forSourceLocation: code) == DocumentPosition(index: 4, offset: 4))
        #expect(document.sourceLocation(of: DocumentPosition(index: 4, offset: 0)) == text.range(of: "let x").location)
        await window.deactivate()
    }

    /// Source typing that a reload replaced (Use Theirs) once source mode stopped showing goes with the text it was
    /// typed into, rather than staying uncommitted, which would hold saves back and make every change on disk a conflict.
    @Test
    func sourceTypingAReloadReplacedGoesWithIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()
        #expect(session.hasUncommittedEdits)

        // As when ⌘/ leaves source mode while the commit is refused for a reload that's on its way.
        document.needsText = false
        try "# Theirs\n".write(to: session.url, atomically: true, encoding: .utf8)
        await session.checkDisk()
        #expect(session.hasConflict)
        await session.useTheirs()
        try await waitUntil { !session.hasUncommittedEdits }
        await window.deactivate()
    }

    /// The rendered view's edit is refused, and the view shown the document as it is, when the document changed under
    /// it (a reload, or a save that read back differently) since the generation it shows; `acceptsEdits` says so first.
    @Test
    func editsAgainstAReplacedDocumentAreRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { session.phase == .ready }
        let editor = document.renderedEditor
        let change: (inout MarkdownDocument) -> Void = { $0.replaceContent(at: 0, with: .inline(InlineContent(text: "Changed"))) }

        editor.documentGeneration = session.contentGeneration - 1
        // Undo and Redo ask this first, keeping the step they'd otherwise hand over to a refused edit.
        #expect(editor.acceptsEdits?() == false)
        #expect(editor.commit?(change, true) == nil)
        // The view is shown the document as it is on the next turn, not inside the edit that was refused.
        try await waitUntil { editor.documentGeneration == session.contentGeneration }
        #expect(session.document.map { PlainTextProjection.text(of: $0.content(at: 0)) } == "Welcome to Markneat")
        #expect(editor.acceptsEdits?() == true)

        #expect(editor.commit?(change, true) != nil)
        #expect(editor.documentGeneration == session.contentGeneration)
        #expect(session.document.map { PlainTextProjection.text(of: $0.content(at: 0)) } == "Changed")
        await window.deactivate()
    }

    /// A pause in source mode's typing commits what was typed, but not an input method's composition begun since: that
    /// stays composing until the person chooses, and lands with the next commit once they have.
    @Test
    func aPauseLeavesASourceCompositionComposing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let textView = SourceTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        document.editor.textView = textView
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.insertText("日本", replacementRange: NSRange(location: end, length: 0))
        document.editor.onTextChange?()
        textView.setMarkedText("ご", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: .milliseconds(300))
        try await waitUntil { document.session?.hasUncommittedEdits == false }
        #expect(textView.hasMarkedText())
        let paused = String(utf8: MarkdownSerializer.serialize(try #require(document.session?.document)).bytes)
        #expect(paused.contains("日本"))
        #expect(!paused.contains("ご"))

        // Autosave's timers sleep too by now: the pause's is one more.
        let sleeping = app.clock.pendingSleepers
        textView.insertText("語", replacementRange: NSRange(location: NSNotFound, length: 0))
        document.editor.onTextChange?()
        await app.clock.waitForSleepers(sleeping + 1)
        app.clock.advance(by: .milliseconds(300))
        try await waitUntil { document.session?.hasUncommittedEdits == false }
        let saved = try #require(document.session?.document)
        let text = String(utf8: MarkdownSerializer.serialize(saved).bytes)
        #expect(text.contains("日本語"))
        #expect(!text.contains("ご"))
        await window.deactivate()
    }
}
