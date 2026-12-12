import AppKit
import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatEditor

/// Source mode's input-method compositions. AppKit reports no change for marked text, so the editor tells the app as
/// one opens and closes, and the session holds it as it holds typing not yet committed.
extension WorkspaceWindowModelTests {
    /// A composition holds the session though nothing was typed before it, and through a pause: a change on disk while
    /// it's open is a conflict, not a reload that would take it.
    @Test
    func aSourceCompositionHoldsTheSession() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.compose("ご")
        #expect(session.hasUncommittedEdits)
        await source.document.commitPendingText(finishingCompositions: false)
        #expect(session.hasUncommittedEdits)

        try "# Theirs\n".write(to: session.url, atomically: true, encoding: .utf8)
        await session.checkDisk()
        #expect(session.hasConflict)
        #expect(source.view.hasMarkedText())
        #expect(source.document.editor.currentText().hasPrefix("ご# Welcome"))

        // Committed, it's typing like any other, which lands once typing pauses.
        let sleeping = app.clock.pendingSleepers
        source.view.insertText("語", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await source.pause(app, from: sleeping)
        try await waitUntil { !session.hasUncommittedEdits }
        #expect(try source.committed().hasPrefix("語# Welcome"))
        await source.window.deactivate()
    }

    /// A note naming itself after its first line renames at once, with a file operation under way; the links to it
    /// follow once that's done, leaving a composition begun meanwhile for the person to finish.
    @Test
    func anAutoNamesLinksFollowInTurnAndLeaveACompositionBe() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let window = source.window
        let index = source.session.url.deletingLastPathComponent().appendingPathComponent("Index.md")
        try Data("[w](Welcome.md)\n".utf8).write(to: index)
        app.services.workspaceState.setAutoNamed(true, "Welcome.md", in: window.workspace)
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (started, begin) = AsyncStream<Void>.makeStream()
        let busy = Task { await window.serially { begin.yield(); for await _ in gate {} } }
        for await _ in started {
            break
        }

        let naming = Task { await window.autoName() }
        try await waitUntil { window.openFile != "Welcome.md" }
        let name = try #require(window.openFile)
        #expect(try String(contentsOf: index, encoding: .utf8) == "[w](Welcome.md)\n")
        source.compose("ご")
        release.finish()
        await busy.value
        await naming.value
        #expect(try String(contentsOf: index, encoding: .utf8) == "[w](\(name.replacingOccurrences(of: " ", with: "%20")))\n")
        #expect(source.view.hasMarkedText())
        await window.deactivate()
    }

    /// A pause in typing leaves a composition to the person, and the typing before it waits for it, still held: its
    /// text isn't chosen yet. Once it ends, the typing lands a pause later.
    @Test
    func aPauseWaitsForASourceComposition() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.view.insertText("日本", replacementRange: source.end)
        source.compose("ご")
        await source.document.commitPendingText(finishingCompositions: false)
        #expect(session.hasUncommittedEdits)
        #expect(source.view.hasMarkedText())
        #expect(try !source.committed().contains("ご"))

        // Cancelled where it began, it changes nothing AppKit reports; what was typed lands all the same.
        let sleeping = app.clock.pendingSleepers
        source.cancel()
        try await source.pause(app, from: sleeping)
        try await waitUntil { !session.hasUncommittedEdits }
        #expect(try source.committed().contains("日本"))
        await source.window.deactivate()
    }

    /// A composition over a selection takes the selected text out of the view as it begins, which AppKit reports no
    /// change for: cancelling the composition is the change, which deletes the selection.
    @Test
    func cancellingASourceCompositionOverASelectionDeletesIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.view.setSelectedRange((source.view.string as NSString).range(of: "Welcome"))
        source.compose("ご")
        #expect(try source.committed().hasPrefix("# Welcome to Markneat"))

        let sleeping = app.clock.pendingSleepers
        source.cancel()
        try await source.pause(app, from: sleeping)
        try await waitUntil { !session.hasUncommittedEdits }
        #expect(try source.committed().hasPrefix("#  to Markneat"))
        await source.window.deactivate()
    }

    /// A composition emptied and begun again in one turn, as Kotoeri's reconversion does, holds the session throughout.
    @Test
    func aSourceCompositionBegunAgainStaysHeld() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.compose("ご")
        source.cancel()
        #expect(session.hasUncommittedEdits)
        source.compose("ご")
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(session.hasUncommittedEdits)
        await source.window.deactivate()
    }

    /// A commit takes the text as it begins: a composition begun before its task starts stays out of it, and holds the
    /// session once the commit has landed.
    @Test
    func aCompositionBegunAsACommitStartsStaysOutOfIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.view.insertText("日本", replacementRange: source.end)
        let committing = Task { await source.document.commitPendingText(finishingCompositions: false) }
        // Main-actor tasks run in order: the commit gets as far as starting its task, which runs after this one.
        let composing = Task { source.compose("ご") }
        await composing.value
        await committing.value
        let committed = try source.committed()
        #expect(committed.contains("日本"))
        #expect(!committed.contains("ご"))
        #expect(session.hasUncommittedEdits)
        await source.window.deactivate()
    }

    /// A key composed while ⌘/ commits source mode's text lands before the rendered view shows: landed as the source
    /// view went, its commit would replace the rendered view's first edits with the text source mode had.
    @Test
    func aCompositionBegunAsSourceModeClosesLandsFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.view.setSelectedRange(source.end)
        source.view.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
        // Main-actor tasks run in order: the switch gets as far as its commit's task, which runs after the composition.
        let switching = Task { await source.window.toggleSource() }
        let composing = Task { source.compose("ご") }
        await composing.value
        await switching.value
        #expect(!source.window.showsSource)
        #expect(!source.view.hasMarkedText())
        #expect(try source.committed().contains("日本ご"))
        try await waitUntil { !session.hasUncommittedEdits }
        await source.window.deactivate()
    }

    /// A ⌘/ back while the switch's commit parses leaves a key composed meanwhile composing: the switch is off, and so is
    /// landing it early.
    @Test
    func aSwitchTakenBackLeavesACompositionComposing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.view.setSelectedRange(source.end)
        source.view.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
        // Main-actor tasks run in order: the switch gets as far as its commit's task, then the composition, then ⌘/ back.
        let switching = Task { await source.window.toggleSource() }
        let composing = Task { source.compose("ご") }
        let back = Task { await source.window.toggleSource() }
        await composing.value
        await back.value
        await switching.value
        #expect(source.window.showsSource)
        #expect(source.view.hasMarkedText())
        #expect(session.hasUncommittedEdits)
        #expect(try !source.committed().contains("ご"))
        await source.window.deactivate()
    }

    /// A window closing mid-composition saves it as typed: SwiftUI lets go of the view before the window's model finishes
    /// editing, where nothing would commit a composition still marked.
    @Test
    func aWindowClosingMidCompositionSavesIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        let url = session.url
        source.compose("ご")
        source.document.editor.detach(source.view)
        await source.window.deactivate()
        #expect(try contents(of: url).hasPrefix("ご# Welcome"))
    }

    /// Use Theirs over a composition takes it with the typing it was among, and lets the session go.
    @Test
    func useTheirsTakesASourceComposition() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let source = try await OpenSource(app)
        let session = source.session
        source.compose("ご")
        try "# Theirs\n".write(to: session.url, atomically: true, encoding: .utf8)
        await session.checkDisk()
        #expect(session.hasConflict)

        let loads = source.document.textLoads
        await source.window.useVersionOnDisk()
        try await waitUntil { source.document.textLoads > loads }
        #expect(source.document.editor.currentText() == "# Theirs\n")
        #expect(!source.view.hasMarkedText())
        try await waitUntil { !session.hasUncommittedEdits }
        await source.window.deactivate()
    }
}

/// `Welcome.md` open in source mode, its text in an off-screen view that reports changes as the window's does.
@MainActor
private struct OpenSource {
    let window: WorkspaceWindowModel
    let document: OpenDocument
    let session: DocumentSession
    let view: SourceTextView
    /// The view's delegate, which it holds weakly.
    let coordinator: SourceEditorView.Coordinator

    init(_ app: TestApp) async throws {
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        // TextKit 1, as the window's (`SourceEditorView`): AppKit handles marked text differently in TextKit 2.
        let view = SourceTextView(usingTextLayoutManager: false)
        let coordinator = SourceEditorView.Coordinator(controller: document.editor)
        view.delegate = coordinator
        document.editor.textView = view
        self.coordinator = coordinator
        self.window = window
        self.document = document
        self.session = session
        self.view = view
    }

    /// The caret at the end of the text.
    var end: NSRange {
        NSRange(location: (view.string as NSString).length, length: 0)
    }

    /// Composes `text` over the selection, as an input method's first marked text.
    func compose(_ text: String) {
        let caret = NSRange(location: (text as NSString).length, length: 0)
        view.setMarkedText(text, selectedRange: caret, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Empties the composition, as Esc does in an input method.
    func cancel() {
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Lets typing pause long enough to commit, once the commit's timer joins the `sleeping` already pending; fails,
    /// rather than waiting forever, when none does.
    func pause(_ app: TestApp, from sleeping: Int) async throws {
        for _ in 0..<20 where app.clock.pendingSleepers <= sleeping {
            await Task.yield()
        }
        try #require(app.clock.pendingSleepers > sleeping)
        app.clock.advance(by: .milliseconds(300))
    }

    /// The session's document, as it would save.
    func committed() throws -> String {
        String(utf8: MarkdownSerializer.serialize(try #require(session.document)).bytes)
    }
}
