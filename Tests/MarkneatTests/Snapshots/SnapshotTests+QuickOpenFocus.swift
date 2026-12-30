import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

/// Where the keyboard goes as Quick Open and the workspace's search hand it on. They host windows, which in this target
/// only this suite's tests may do.
extension SnapshotTests {
    /// Escape gives the keyboard back to the block it came from; once a reload has shown the file afresh, that block's
    /// view may show another block, so the view takes it instead, and typing never lands in another block.
    @Test
    @MainActor
    func escapeFromQuickOpenAfterAReloadTypesIntoNoOtherBlock() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n\nThree.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 2, offset: 2))
        #expect(hosted.host.firstResponder is TextBlockView)
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        let session = try #require(hosted.window.document?.session)
        try coordinatedWrite("Zero.\n\nOne.\n\nTwo.\n\nThree.\n", to: session.url)
        await session.checkDisk()
        #expect(await hosted.settle { list.engine.document?.leaves.count == 4 })
        hosted.window.closeQuickOpen()
        #expect(await hosted.settle { !hosted.quickOpenHasKeyboard && hosted.host.firstResponder !== hosted.host })

        if let block = hosted.host.firstResponder as? TextBlockView {
            let caret = try #require(list.engine.caretPosition(in: block))
            #expect(list.engine.document.map { PlainTextProjection.text(of: $0.content(at: caret.index)) } == "Three.")
        } else {
            #expect(hosted.host.firstResponder === list.canvas)
        }
        await hosted.window.deactivate()
    }

    /// Escape gives the keyboard back to the selection its block had once that block scrolled away, its view hidden in
    /// the pool, without scrolling back to it.
    @Test
    @MainActor
    func escapeFromQuickOpenAfterAScrollGivesTheSelectionBack() async throws {
        let code = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let hosted = try await HostedWorkspace(files: ["Note.md": "First words here.\n\n```\n\(code)\n```\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 11), focus: DocumentPosition(index: 0, offset: 6))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })
        // The code block alone fills the view at the end, so no block takes the paragraph's view from the pool.
        list.engine.scroll(toTop: list.engine.scrollLimits.upper)
        list.engine.tileBlocks()
        try #require(block.isHiddenOrHasHiddenAncestor)
        let top = list.engine.visibleTop
        hosted.window.closeQuickOpen()
        #expect(await hosted.settle { !hosted.quickOpenHasKeyboard && hosted.host.firstResponder !== hosted.host })
        let focused = try #require(hosted.host.firstResponder as? TextBlockView)
        #expect(list.engine.caretPosition(in: focused)?.index == 0 && focused.selectedRange() == NSRange(location: 6, length: 5))
        #expect(focused.anchorLocation == 11)
        #expect(list.engine.visibleTop == top)
        await hosted.window.deactivate()
    }

    /// Escape gives the keyboard back to a text field that had it (the sidebar's search), its caret where it was, not
    /// to the field editor it shared with Quick Open's field.
    @Test
    @MainActor
    func escapeFromQuickOpenGivesATextFieldTheKeyboardBack() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
        #expect(hosted.host.makeFirstResponder(search))
        let editor = try #require(search.currentEditor() as? NSTextView)
        editor.insertText("Alp", replacementRange: editor.selectedRange())
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.closeQuickOpen()
        #expect(await hosted.settle { hosted.searchFieldHasKeyboard })
        // Where its caret was, not with its text selected for the next key to replace.
        #expect(search.currentEditor()?.selectedRange == NSRange(location: 3, length: 0))
        await hosted.window.deactivate()
    }

    /// The toolbar's New File is outside the click that closes Quick Open.
    @Test
    @MainActor
    func newFileFromQuickOpenClosesItAndKeepsTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        await hosted.window.newFile()
        #expect(!hosted.window.showsQuickOpen)
        let opened = try await hosted.list()
        _ = await hosted.settle { false }
        #expect((hosted.host.firstResponder as? NSView)?.isDescendant(of: opened.canvas) == true)
        #expect(hosted.window.openFile == "Untitled.md")
        await hosted.window.deactivate()
    }

    /// A pick that opens nothing (its file went meanwhile) gives the keyboard back to the file still open.
    @Test
    @MainActor
    func aQuickOpenPickThatOpensNothingGivesTheKeyboardBack() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        try FileManager.default.removeItem(at: hosted.notes.appendingPathComponent("B.md"))
        hosted.window.openQuickly("B.md")
        try await waitUntil { hosted.window.keyboard == .rendered }
        #expect(hosted.host.firstResponder is TextBlockView)
        #expect(hosted.window.openFile == "A.md")
        await hosted.window.deactivate()
    }

    /// A pick refused for edits that won't save asks first, the keyboard back in the block it came from meanwhile:
    /// keeping them leaves it there, and discarding them gives it to the file picked. Where the person put it while the
    /// file saved, it stays.
    @Test(arguments: [false, true], [false, true])
    @MainActor
    func aQuickOpenPickRefusedForUnsavedEditsLeavesTheKeyboardSomewhere(discarding: Bool, movingKeyboard: Bool) async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        let session = try #require(hosted.window.document?.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine.\n")) }
        try coordinatedWrite("Theirs.\n", to: session.url)
        try await waitUntil { session.hasConflict }
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.openQuickly("B.md")
        if movingKeyboard {
            let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
            #expect(hosted.host.makeFirstResponder(search))
        }
        try await waitUntil { hosted.window.confirmation != nil }
        let question = hosted.window.confirmation
        _ = await hosted.settle { hosted.host.attachedSheet != nil }
        hosted.window.confirmation = nil
        if discarding, case .discardUnsavedEdits(_, let next, _) = question {
            await hosted.window.discardUnsavedEdits(then: next)
            #expect(hosted.window.openFile == "B.md")
            let opened = try await hosted.list()
            if movingKeyboard {
                _ = await hosted.settle { false }
                #expect(hosted.searchFieldHasKeyboard)
            } else {
                #expect(await hosted.settle { (hosted.host.firstResponder as? NSView)?.isDescendant(of: opened.canvas) == true })
            }
        } else if movingKeyboard {
            #expect(hosted.searchFieldHasKeyboard)
        } else {
            #expect(hosted.host.firstResponder is TextBlockView)
            #expect(list.engine.caretPosition() == DocumentPosition(index: 0, offset: 2))
        }
        await hosted.window.deactivate()
    }

    /// A pick made from a text field and refused for edits that won't save gives the field the keyboard back while the
    /// question shows; discarding the edits gives it to the file picked.
    @Test
    @MainActor
    func aQuickOpenPickFromAFieldDiscardedGivesTheFileTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let session = try #require(hosted.window.document?.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine.\n")) }
        try coordinatedWrite("Theirs.\n", to: session.url)
        try await waitUntil { session.hasConflict }
        let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
        #expect(hosted.host.makeFirstResponder(search))
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.openQuickly("B.md")
        try await waitUntil { hosted.window.confirmation != nil }
        #expect(await hosted.settle { hosted.searchFieldHasKeyboard })
        guard case .discardUnsavedEdits(_, let next, _) = hosted.window.confirmation else {
            Issue.record("Expected the question about discarding")
            await hosted.window.deactivate()
            return
        }
        hosted.window.confirmation = nil
        await hosted.window.discardUnsavedEdits(then: next)
        let opened = try await hosted.list()
        #expect(await hosted.settle { (hosted.host.firstResponder as? NSView)?.isDescendant(of: opened.canvas) == true })
        await hosted.window.deactivate()
    }

    /// Picking the file being left, while the switch away from it is refused for edits that won't save, leaves the
    /// keyboard in the block it came from, the caret where it was.
    @Test
    @MainActor
    func aQuickOpenPickOfTheFileBeingLeftKeepsItsCaret() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        let session = try #require(hosted.window.document?.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("Mine.\n")) }
        try coordinatedWrite("Theirs.\n", to: session.url)
        try await waitUntil { session.hasConflict }
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        let leaving = Task { await hosted.window.open("B.md") }
        await Task.yield()
        hosted.window.openQuickly("A.md")
        try await waitUntil { hosted.window.confirmation != nil }
        #expect(await hosted.settle { hosted.host.attachedSheet != nil })
        #expect(hosted.host.firstResponder is TextBlockView)
        #expect(list.engine.caretPosition() == DocumentPosition(index: 0, offset: 2))
        hosted.window.confirmation = nil
        await leaving.value
        #expect(hosted.window.openFile == "A.md")
        await hosted.window.deactivate()
    }

    /// A pick of a file another window has shows it's open there, and the sidebar's list takes the keyboard, as when the
    /// file is picked there.
    @Test
    @MainActor
    func aQuickOpenPickOpenElsewhereGivesTheSidebarTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let other = await hosted.app.window(.internal(.notes), sourceMode: false)
        await other.open("B.md")
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.openQuickly("B.md")
        try await waitUntil {
            if case .elsewhere = hosted.window.document?.content { true } else { false }
        }
        #expect(await hosted.settle { hosted.host.firstResponder is NSTableView })
        await other.deactivate()
        await hosted.window.deactivate()
    }

    /// A pick that can't be read, or isn't text, leaves the sidebar's list the keyboard, to go on to another file. Where
    /// the person put it while the file loaded, it stays.
    @Test(arguments: [false, true], [false, true])
    @MainActor
    func aQuickOpenPickThatCannotOpenGivesTheSidebarTheKeyboard(isBinary: Bool, movingKeyboard: Bool) async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": isBinary ? "\0" : "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        if !isBinary {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: hosted.notes.appendingPathComponent("B.md").path)
        }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.openQuickly("B.md")
        if movingKeyboard {
            let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
            #expect(hosted.host.makeFirstResponder(search))
        }
        try await waitUntil {
            if case .failed = hosted.window.document?.session?.phase { true } else { false }
        }
        if movingKeyboard {
            _ = await hosted.settle { false }
            #expect(hosted.searchFieldHasKeyboard)
        } else {
            #expect(await hosted.settle { hosted.host.firstResponder is NSTableView })
        }
        #expect(hosted.window.openFile == "B.md" && hosted.window.selectedPath == "B.md")
        await hosted.window.deactivate()
    }

    /// The list takes the keyboard as asked: for Quick Open's pick only if nothing has it, for another window's drop of
    /// its item from the editor too, so Edit ▸ Undo reaches the move; but never from a rename or Quick Open.
    @Test
    @MainActor
    func theListTakesTheKeyboardFromTheEditorForADropAlone() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n", "B.md": "Beta.\n"], open: "A.md")
        defer { hosted.close() }
        let canvas = try await hosted.list().canvas
        #expect(hosted.host.makeFirstResponder(canvas))

        hosted.window.wantsListFocus = .ifFree
        #expect(await hosted.settle { hosted.window.wantsListFocus == nil })
        #expect(hosted.host.firstResponder === canvas)
        hosted.window.wantsListFocus = .always
        #expect(await hosted.settle { hosted.host.firstResponder is NSTableView })

        hosted.window.beginRename("B.md")
        let renaming = { (hosted.host.firstResponder as? NSTextView)?.isFieldEditor == true }
        #expect(await hosted.settle(renaming))
        hosted.window.wantsListFocus = .always
        #expect(await hosted.settle { hosted.window.wantsListFocus == nil })
        #expect(renaming() && hosted.window.renaming == "B.md")
        hosted.window.renaming = nil

        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })
        hosted.window.wantsListFocus = .always
        #expect(await hosted.settle { hosted.window.wantsListFocus == nil })
        #expect(hosted.quickOpenHasKeyboard)
        await hosted.window.deactivate()
    }

    /// Find in Workspace takes the keyboard from Quick Open to the sidebar's search field, closing Quick Open.
    @Test
    @MainActor
    func findInWorkspaceClosesQuickOpen() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        hosted.window.showQuickOpen()
        #expect(await hosted.settle { hosted.quickOpenHasKeyboard })

        hosted.window.findInWorkspace()
        try await waitUntil { !hosted.window.showsQuickOpen }
        #expect(await hosted.settle { hosted.searchFieldHasKeyboard })
        await hosted.window.deactivate()
    }
}

/// A workspace window over the Notes workspace, hosted in a window of its own, showing `open` in the rendered view.
@MainActor
struct HostedWorkspace {
    let app: TestApp
    let window: WorkspaceWindowModel
    let host: NSWindow
    let notes: URL

    /// Hosts a window over the Notes workspace holding `files`, with `open` showing once it, or its start, shows;
    /// `preparing` runs on each session before it opens.
    init(files: [String: String], open: String, preparing: @escaping (DocumentSession) -> Void = { _ in }) async throws {
        let app = TestApp()
        self.app = app
        app.services.sessions.preparingSession = preparing
        do {
            notes = try #require(app.services.workspaces.directory(for: .notes))
            for (name, text) in files {
                try Data(text.utf8).write(to: notes.appendingPathComponent(name))
            }
        } catch {
            app.cleanUp()
            throw error
        }
        window = await app.window(.internal(.notes), sourceMode: false)
        host = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 900, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: WorkspaceWindow(model: window, mac: app.mac))
        window.attach(host)
        await window.open(open)
        let opened = window
        do {
            let document = try #require(window.document)
            try await waitUntil {
                (document.session?.phase == .ready || document.session?.preview != nil) && opened.document === document
            }
        } catch {
            close()
            throw error
        }
    }

    /// The rendered view showing the open file, once it shows it.
    func list() async throws -> BlockListView {
        var found: BlockListView?
        _ = await settle {
            found = host.contentView.flatMap { Self.find(BlockListView.self, in: $0) }
            return found?.engine.document != nil && found?.controller === window.document?.renderedEditor
        }
        return try #require(found)
    }

    /// Whether Quick Open's field has the keyboard.
    var quickOpenHasKeyboard: Bool {
        guard let editor = host.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField else {
            return false
        }
        return field.placeholderString == "Open Quickly"
    }

    /// Whether the sidebar's search field has the keyboard.
    var searchFieldHasKeyboard: Bool {
        guard let editor = host.firstResponder as? NSTextView, editor.isFieldEditor else {
            return false
        }
        return editor.delegate is NSSearchField
    }

    /// Lays the window out and lets the main actor run until `condition` holds, or gives up after a bounded number of
    /// turns, returning whether it held. Turns while the open file loads don't count: a busy Mac can take far more to read it.
    func settle(_ condition: () -> Bool) async -> Bool {
        var turns = 0
        while turns < 200, !Task.isCancelled {
            turns += window.document?.session?.phase == .loading ? 0 : 1
            host.layoutIfNeeded()
            host.contentView?.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            if condition() {
                return true
            }
            await Task.yield()
        }
        return condition()
    }

    func close() {
        host.close()
        app.cleanUp()
    }

    static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        (view as? View) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}
