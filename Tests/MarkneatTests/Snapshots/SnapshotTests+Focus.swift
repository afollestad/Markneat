import AppKit
@testable import MarkneatEditor
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

/// Where the keyboard goes as the open file switches between source mode and the rendered view. Here because these
/// host windows, which only this suite does in this target.
extension SnapshotTests {
    /// Leaving source mode with ⌘/ hands the keyboard to the rendered view, so typing and the scroll keys still work.
    @Test
    @MainActor
    func renderedViewTakesTheKeyboardFromSourceMode() async throws {
        let pane = try await Self.hostDocumentPane()
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        let content = try #require(host.contentView)
        let source = try #require(Self.find(NSTextView.self, in: content))
        #expect(host.makeFirstResponder(source))

        await window.toggleSource()
        let list = try #require(await Self.settled(host) { Self.find(BlockListView.self, in: $0) })
        // The caret goes to the block source mode's caret was in, which takes the keyboard.
        try await waitUntil { (host.firstResponder as? NSView).map { $0 === list.canvas || $0.isDescendant(of: list.canvas) } == true }
        await window.deactivate()
    }

    @Test(arguments: [true, false], [true, false])
    @MainActor
    func aNoteComesBackWhereItWasOnceUnlockedAgain(inSource: Bool, fileIsGone: Bool) async throws {
        let text = (0..<300).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let pane = try await Self.hostDocumentPane(markdown: text)
        let (window, host, notes) = (pane.window, pane.host, pane.app.services.notes)
        defer { pane.close() }
        let session = try #require(window.document?.session)
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(session.url, in: session.url.deletingLastPathComponent())
        if inSource {
            await window.toggleSource()
        }
        func place() async throws -> NSScrollView {
            try #require(await Self.settled(host) { content in
                inSource ? window.document?.editor.textView?.enclosingScrollView : Self.find(BlockListView.self, in: content)
            })
        }
        let before = try await place()
        if inSource {
            let source = try await Self.sourceView(of: window, in: host)
            source.setSelectedRange(NSRange(location: 30, length: 4))
            source.layoutManager?.ensureLayout(forCharacterRange: NSRange(location: 0, length: source.string.utf16.count))
            source.sizeToFit()
        }
        before.contentView.scroll(to: NSPoint(x: 0, y: 2000))
        before.reflectScrolledClipView(before.contentView)
        host.displayIfNeeded()
        if fileIsGone {
            // Its text stays behind the gate, saved nowhere else.
            try FileManager.default.removeItem(at: session.url)
            await session.checkDisk()
        }
        await notes.relock()
        #expect(session.isGated == fileIsGone)
        _ = await Self.settled(host) { Self.find(NSSecureTextField.self, in: $0) }
        try await waitUntil { fileIsGone || window.document?.editor.currentText().isEmpty == true }

        #expect(try await notes.unlock("one", for: fileIsGone ? session.url : nil) == .opened)
        try await waitUntil { session.phase == .ready && !session.isShut }
        let after = try await place()
        try await waitUntil { after.contentView.bounds.minY > 0 }
        #expect(abs(after.contentView.bounds.minY - 2000) < 30)
        if inSource {
            #expect(window.document?.editor.textView?.selectedRange() == NSRange(location: 30, length: 4))
        }
        await window.deactivate()
    }

    @Test(arguments: [true, false])
    @MainActor
    func aLockedNoteAsksForTouchIDOnceThePersonIsBack(leavesBeforeLocking: Bool) async throws {
        let pane = try await Self.hostDocumentPane(markdown: "Text\n")
        let (window, host, notes) = (pane.window, pane.host, pane.app.services.notes)
        defer { pane.close() }
        let session = try #require(window.document?.session)
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(session.url, in: session.url.deletingLastPathComponent())
        notes.isLeft = leavesBeforeLocking
        await notes.relock()
        host.contentView = NSHostingView(rootView: DocumentPane(model: window).environment(\.controlActiveState, .key))
        _ = try #require(await Self.settled(host) { Self.find(NSSecureTextField.self, in: $0) })
        for _ in 0..<20 {
            host.layoutIfNeeded()
            await Task.yield()
        }
        #expect(!notes.isUnlocked)
        // In one turn, nothing is drawn in between.
        notes.isLeft = true
        notes.isLeft = false
        try await waitUntil { notes.isUnlocked }
        await window.deactivate()
    }

    /// The sidebar, or anything else that has the keyboard, keeps it when the rendered view appears.
    @Test
    @MainActor
    func renderedViewLeavesTheKeyboardWhereItIs() async throws {
        let pane = try await Self.hostDocumentPane()
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        host.contentView?.addSubview(field)
        #expect(host.makeFirstResponder(field))
        let editor = host.firstResponder

        await window.toggleSource()
        _ = await Self.settled(host) { Self.find(BlockListView.self, in: $0) }
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(host.firstResponder === editor)
        await window.deactivate()
    }

    /// Format, Insert, and Find follow the keyboard as the window's first responder moves: on while the file's text has
    /// it in either mode (Find in the find bar too), off while anything else does, where their shortcuts would do nothing.
    /// Source mode leaves the rendered view's own commands off.
    @Test
    @MainActor
    func editorCommandsFollowTheKeyboard() async throws {
        let pane = try await Self.hostDocumentPane(markdown: "Intro.\n\n- one\n")
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        window.attach(host)
        let list = try #require(await Self.settled(host) { Self.find(BlockListView.self, in: $0) })
        try await waitUntil { list.engine.document != nil }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        try await waitUntil { window.keyboard == .rendered }
        #expect(window.takesEditorCommands)
        #expect(window.takesRenderedCommands)
        #expect(window.takes(.exitCodeBlock))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        host.contentView?.addSubview(field)
        #expect(host.makeFirstResponder(field))
        try await waitUntil { window.keyboard == nil }
        #expect(!window.takesEditorCommands)

        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showFindInterface.rawValue
        list.performFindAction(show)
        let search = try #require(list.findBarView.flatMap { Self.find(NSTextField.self, in: $0) })
        #expect(host.makeFirstResponder(search))
        try await waitUntil { window.keyboard == .findBar }
        #expect(!window.takesEditorCommands)

        await window.toggleSource()
        let source = try await Self.sourceView(of: window, in: host)
        #expect(host.makeFirstResponder(source))
        try await waitUntil { window.keyboard == .source }
        #expect(window.takesEditorCommands)
        #expect(window.takesFormatting)
        #expect(!window.takesRenderedCommands)
        #expect(window.takes(.bold))
        for command in [MenuCommand.selectBlock, .duplicate, .exitCodeBlock] {
            #expect(!window.takes(command), "\(command)")
        }
        #expect(MenuCommand.bold.isValid(in: host))
        #expect(!MenuCommand.exitCodeBlock.isValid(in: host))
        #expect(!TableCommand.addRowBelow.isValid(in: host))
        let editor = try #require(window.document?.editor)
        #expect(editor.contextMenuItems?().first?.title == MenuCommand.bold.title)
        #expect(editor.chooseImages != nil && editor.onImportingImages != nil)
        await window.deactivate()
    }

    /// The toolbar's formatting goes off as the open file stops being writable, though the rendered view keeps the
    /// keyboard: its buttons never open to ask the view, as the menus' items do.
    @Test
    @MainActor
    func toolbarFormattingIsOffOverAReadOnlyFile() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        try await waitUntil { hosted.window.keyboard == .rendered }
        #expect(hosted.window.takesFormatting)

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: session.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: session.url.path) }
        await session.checkDisk()
        try await waitUntil { session.readOnlyReason == .notWritable }
        #expect(hosted.window.takesEditorCommands)
        #expect(!hosted.window.takesFormatting)
        await hosted.window.deactivate()
    }

    /// As a menu opens, Format's items ask the rendered view whether they'd act there: Indent and Move Block Up only
    /// where there's an item to indent or a block to pass, a table's commands only in a table, and none while the
    /// keyboard is elsewhere.
    @Test
    @MainActor
    func formatItemsAskTheRenderedViewAsAMenuOpens() async throws {
        let pane = try await Self.hostDocumentPane(markdown: "Intro.\n\n- one\n- two\n\n| a | b |\n| - | - |\n| 1 | 2 |\n")
        let (window, host) = (pane.window, pane.host)
        defer { pane.close() }
        let list = try #require(await Self.settled(host) { Self.find(BlockListView.self, in: $0) })
        try await waitUntil { list.engine.document != nil }
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        #expect(MenuCommand.bold.isValid(in: host))
        #expect(MenuCommand.moveBlockDown.isValid(in: host))
        for command in [MenuCommand.indent, .outdent, .moveBlockUp, .exitCodeBlock] {
            #expect(!command.isValid(in: host), "\(command)")
        }
        #expect(!TableCommand.addRowBelow.isValid(in: host))

        list.engine.placeCaret(at: DocumentPosition(index: 2, offset: 1))
        for command in [MenuCommand.indent, .outdent, .moveBlockUp] {
            #expect(command.isValid(in: host), "\(command)")
        }

        // In a table's body row, its commands act, deleting the row among them; in its header, every one but that.
        list.engine.placeCaret(at: DocumentPosition(index: 5, offset: 0))
        #expect(TableCommand.addRowBelow.isValid(in: host))
        #expect(TableCommand.deleteRow.isValid(in: host))
        list.engine.placeCaret(at: DocumentPosition(index: 3, offset: 0))
        #expect(TableCommand.addRowBelow.isValid(in: host))
        #expect(!TableCommand.deleteRow.isValid(in: host))

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        host.contentView?.addSubview(field)
        #expect(host.makeFirstResponder(field))
        #expect(!MenuCommand.bold.isValid(in: host))
        #expect(!MenuCommand.indent.isValid(in: host))
        await window.deactivate()
    }

    /// Typing in the rendered view builds no theme: building one looks up a named family's fonts, and each keystroke
    /// changes the document, which only the view showing it reads.
    @Test
    @MainActor
    func typingBuildsNoTheme() async throws {
        let pane = try await Self.hostDocumentPane(markdown: "Intro.\n\n- one\n")
        defer { pane.close() }
        let list = try #require(await Self.settled(pane.host) { Self.find(BlockListView.self, in: $0) })
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 6))
        let view = try #require(pane.host.firstResponder as? NSTextView)
        let builds = pane.window.editorThemeBuilds
        #expect(builds > 0)
        for key in ["a", "b", "c"] {
            view.insertText(key, replacementRange: view.selectedRange())
            _ = await Self.settled(pane.host) { _ in nil as Bool? }
        }
        #expect(pane.window.document?.session?.document.map { MarkdownSerializer.serialize($0).bytes } == Array("Intro.abc\n\n- one\n".utf8))
        #expect(pane.window.editorThemeBuilds == builds)
        await pane.window.deactivate()
    }

    /// `DocumentPane` in a window, showing Welcome.md in source mode with its text loaded; or, given `markdown`, a note
    /// holding it in the rendered view.
    private static func hostDocumentPane(markdown: String? = nil) async throws -> HostedPane {
        let app = TestApp()
        if let markdown {
            let notes = try #require(app.services.workspaces.directory(for: .notes))
            try Data(markdown.utf8).write(to: notes.appendingPathComponent("Note.md"))
        }
        let window = await app.window(.internal(.notes), sourceMode: markdown == nil)
        await window.open(markdown == nil ? "Welcome.md" : "Note.md")
        let document = try #require(window.document)
        if markdown == nil {
            try await waitUntil { document.isTextLoaded }
        } else {
            try await waitUntil { document.session?.phase == .ready }
        }
        let host = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 600, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        host.isReleasedWhenClosed = false
        host.contentView = NSHostingView(rootView: DocumentPane(model: window))
        _ = await settled(host) { find(NSTextView.self, in: $0) }
        return HostedPane(app: app, window: window, host: host)
    }

    /// Source mode's text view, once the window shows it.
    private static func sourceView(of window: WorkspaceWindowModel, in host: NSWindow) async throws -> NSTextView {
        let editor = try #require(window.document?.editor)
        _ = await settled(host) { _ in editor.textView }
        return try #require(editor.textView)
    }

    /// Lays the window out until `find` turns something up in it, or gives up after a few tries.
    private static func settled<Found>(_ host: NSWindow, _ find: (NSView) -> Found?) async -> Found? {
        for _ in 0..<20 {
            host.layoutIfNeeded()
            host.contentView?.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            if let content = host.contentView, let found = find(content) {
                return found
            }
            await Task.yield()
        }
        return nil
    }

    private static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        (view as? View) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}

/// A workspace window's document pane, hosted in a window of its own.
@MainActor
private struct HostedPane {
    let app: TestApp
    let window: WorkspaceWindowModel
    let host: NSWindow

    func close() {
        host.close()
        app.cleanUp()
    }
}
