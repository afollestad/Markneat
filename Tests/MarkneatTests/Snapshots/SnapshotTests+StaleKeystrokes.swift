import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

/// Typing that arrives just as the file's document is replaced under the rendered view (a reload, a save read back as
/// other blocks) or as the file stops being writable: it lands, never refused for blocks the view no longer shows, as the
/// view takes each document the session replaces as it does (`DocumentSession.onDocumentReplaced`). They host windows,
/// which in this target only this suite's tests may do.
extension SnapshotTests {
    /// A keystroke right after a reload lands in the reloaded document.
    @Test
    @MainActor
    func aKeystrokeRightAfterAReloadLands() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 3))
        let session = try #require(hosted.window.document?.session)

        Self.type("x", in: hosted, asReplacing: session)
        try coordinatedWrite("Zero.\n\nOne.\n\nTwo.\n", to: session.url)
        await session.checkDisk()
        #expect(session.reloadCount == 1)
        #expect(await hosted.settle { Self.shows(session, in: list) })
        #expect(Self.texts(of: session) == ["Zero.", "One.", "Twox."])
        await hosted.window.deactivate()
    }

    /// So does one right after a save the file read back as other blocks.
    @Test
    @MainActor
    func aKeystrokeRightAfterASaveReadBackLands() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "<div>\nhi\n</div>\n\nAfter.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        // `#` in the tag, so the file reads a paragraph and another HTML block there.
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: hosted)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        Self.type("y", in: hosted)

        Self.type("z", in: hosted, asReplacing: session)
        await session.save()
        #expect(session.document?.leaves.count == 3)
        #expect(await hosted.settle { Self.shows(session, in: list) })
        #expect(Self.texts(of: session).last == "yzAfter.")
        await hosted.window.deactivate()
    }

    /// A composition cancelled while a save's read-back waited for it leaves the next keystroke to land: its end reaches
    /// the session, which takes the read-back up, after the cancel, not inside it, where the view couldn't be shown it
    /// before the key arrived.
    @Test
    @MainActor
    func aKeystrokeRightAfterACancelledCompositionLands() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "<div>\nhi\n</div>\n\nAfter.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: hosted)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let view = try #require(hosted.host.firstResponder as? TextBlockView)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(session.hasUncommittedEdits)
        await session.save()
        // Read back as three blocks, which wait for the composition.
        #expect(session.document?.leaves.count == 2)

        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(session.document?.leaves.count == 2)
        Self.type("z", in: hosted)
        #expect(await hosted.settle { Self.shows(session, in: list) })
        #expect(Self.texts(of: session).last == "zAfter.")
        await hosted.window.deactivate()
    }

    /// A keystroke right after that read-back is taken up lands in its blocks: the view shows them as the session takes
    /// them, not at SwiftUI's next update.
    @Test
    @MainActor
    func aKeystrokeRightAfterAHeldReadBackIsTakenUpLands() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "<div>\nhi\n</div>\n\nAfter.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: hosted)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let view = try #require(hosted.host.firstResponder as? TextBlockView)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await session.save()
        #expect(session.document?.leaves.count == 2)

        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await Self.yield { session.document?.leaves.count == 3 }
        #expect(Self.shows(session, in: list))
        Self.type("z", in: hosted)
        #expect(await hosted.settle { Self.shows(session, in: list) })
        #expect(Self.texts(of: session).last == "zAfter.")
        #expect(session.document?.leaves.count == 3)
        await hosted.window.deactivate()
    }

    /// Source mode loaded right after a composition is cancelled, while a save's read-back waited for it, shows what the
    /// file holds: the document isn't counted as the file's while it still sits over the bytes from before that save.
    @Test
    @MainActor
    func sourceModeRightAfterACancelledCompositionShowsTheFile() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "<div>\nhi\n</div>\n\nAfter.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let document = try #require(hosted.window.document)
        let session = try #require(document.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        Self.type("#", in: hosted)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let view = try #require(hosted.host.firstResponder as? TextBlockView)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await session.save()
        let saved = try contents(of: session.url)
        #expect(saved.hasPrefix("<d#iv>"))

        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        // What showing source mode does.
        document.needsText = true
        #expect(document.editor.currentText() == saved)
        await hosted.window.deactivate()
    }

    /// A composition under way as the file stops being writable lands once committed; the file turns read-only after,
    /// as a change on disk waits for it to reload.
    @Test
    @MainActor
    func aCompositionLandsAsTheFileStopsBeingWritable() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 3))
        let view = try #require(hosted.host.firstResponder as? TextBlockView)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: session.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: session.url.path) }
        await session.checkDisk()
        #expect(session.isEditable)
        #expect(await hosted.settle { view.hasMarkedText() && list.isEditable })
        view.unmarkText()
        #expect(Self.texts(of: session) == ["Oneあ."])
        try await waitUntil { session.readOnlyReason == .notWritable }
        #expect(await hosted.settle { !list.isEditable })
        await hosted.window.deactivate()
    }

    /// A composition in the rendered view as another file opens lands in the file it was typed in, which then lets its
    /// session go: nothing waits on a composition that ended with the switch.
    @Test
    @MainActor
    func aCompositionLandsAsAnotherFileOpens() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n", "Other.md": "Two.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 3))
        let view = try #require(hosted.host.firstResponder as? TextBlockView)
        view.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitUntil { session.hasUncommittedEdits }

        await hosted.window.open("Other.md")
        try await waitUntil { !session.hasUncommittedEdits && !session.hasUnsavedChanges }
        #expect(try String(contentsOf: session.url, encoding: .utf8) == "Oneあ.\n")
        #expect(hosted.window.openFile == "Other.md")
        try await waitUntil { session.phase == .closed }
        await hosted.window.deactivate()
    }

    /// Lets the main actor run, a job at a time and without laying the window out, until `condition` holds (10 s at most).
    private static func yield(until condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(condition())
    }

    /// Types `text` the moment the session next replaces its document, right after the app's own handler: before
    /// SwiftUI could update the view, as a key handled first would be.
    private static func type(_ text: String, in hosted: HostedWorkspace, asReplacing session: DocumentSession) {
        let shows = session.onDocumentReplaced
        session.onDocumentReplaced = { [unowned session] in
            shows?()
            session.onDocumentReplaced = shows
            type(text, in: hosted)
        }
    }

    private static func type(_ text: String, in hosted: HostedWorkspace) {
        let view = hosted.host.firstResponder as? TextBlockView
        #expect(view != nil)
        view?.insertText(text, replacementRange: view?.selectedRange() ?? NSRange(location: 0, length: 0))
    }

    /// Whether the view shows the session's document, as SwiftUI's update leaves it.
    private static func shows(_ session: DocumentSession, in list: BlockListView) -> Bool {
        guard let shown = list.engine.document, let document = session.document else {
            return false
        }
        return shown.leaves.isIdentical(to: document.leaves)
    }

    private static func texts(of session: DocumentSession) -> [String] {
        guard let document = session.document else {
            return []
        }
        return (0..<document.leaves.count).map { PlainTextProjection.text(of: document.content(at: $0)) }
    }
}
