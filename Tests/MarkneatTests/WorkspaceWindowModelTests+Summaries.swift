import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

extension WorkspaceWindowModelTests {
    /// The window's file events reach the summaries, so a row's line follows its file's edits.
    @Test
    func aRowsSummaryFollowsItsFile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let file = notes.appendingPathComponent("A.md")
        try Data("# A\n\nOld words. More.\n".utf8).write(to: file)
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Folder"), withIntermediateDirectories: true)

        let window = await app.window(.internal(.notes), sourceMode: false)
        let folder = try #require(window.children(of: "").first { $0.name == "Folder" })
        #expect(window.summary(for: folder) == nil)
        let node = try #require(window.children(of: "").first { $0.name == "A.md" })
        let summary = try #require(window.summary(for: node))
        let watching = Task { await window.watch(summary) }
        try await waitUntil { summary.state == .text("Old words.") }

        try Data("# A\n\nNew words. More.\n".utf8).write(to: file)
        let sleepers = app.clock.pendingSleepers
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: file), flags: [.modified])])
        await app.clock.waitForSleepers(sleepers + 1)
        app.clock.advance(by: .seconds(10))
        try await waitUntil { summary.state == .text("New words.") }

        watching.cancel()
        await watching.value
        await window.deactivate()
    }

    /// The open note's row counts its tasks once edits pause, ahead of its file, and from the file once it closes.
    @Test
    func theOpenNotesRowCountsItsTasksAsBoxesAreChecked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Plan. More.\n\n- [ ] One\n- [ ] Two\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        let node = try #require(window.children(of: "").first { $0.name == "A.md" })
        let summary = try #require(window.summary(for: node))
        await window.open("A.md")
        let session = try #require(window.document?.session)
        // Unwatched, the row reads nothing from disk: the count is the editor's first.
        try await waitUntil { session.phase == .ready && summary.tasks == TaskProgress(done: 0, total: 2) }

        let paused = app.clock.now.advanced(by: OpenDocument.outlineDelay)
        session.edit { $0.setTask(true, ofItemAt: 0, around: 1) }
        await app.clock.waitForSleep(until: paused)
        #expect(summary.tasks == TaskProgress(done: 0, total: 2))
        app.clock.advance(by: OpenDocument.outlineDelay)
        try await waitUntil { summary.tasks == TaskProgress(done: 1, total: 2) }
        let watch = app.services.summaries.beginWatching(summary)

        await window.closeOpenFile()
        await app.services.summaries.settled()
        #expect(summary.tasks == TaskProgress(done: 1, total: 2))
        let saved = try String(contentsOf: notes.appendingPathComponent("A.md"), encoding: .utf8)
        #expect(saved.contains("- [x] One"))
        try await changeOnDisk("- [x] One\n- [x] Two\n", in: app, until: { summary.tasks == TaskProgress(done: 2, total: 2) })

        // Closing the window lets go of the editor's count too.
        await window.open("A.md")
        try await waitUntil { window.document?.session?.phase == .ready }
        await window.deactivate()
        try await changeOnDisk("- [ ] One\n- [ ] Two\n", in: app, until: { summary.tasks == TaskProgress(done: 0, total: 2) })
        watch.end()
    }

    @Test
    func aWindowShowingTheNoteOpenElsewhereKeepsTheOwnersCount() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Plan. More.\n\n- [ ] One\n- [ ] Two\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let first = await app.window(.internal(.notes), sourceMode: false)
        let node = try #require(first.children(of: "").first { $0.name == "A.md" })
        let summary = try #require(first.summary(for: node))
        await first.open("A.md")
        let session = try #require(first.document?.session)
        try await waitUntil { session.phase == .ready && summary.tasks == TaskProgress(done: 0, total: 2) }
        let paused = app.clock.now.advanced(by: OpenDocument.outlineDelay)
        session.edit { $0.setTask(true, ofItemAt: 0, around: 1) }
        await app.clock.waitForSleep(until: paused)
        app.clock.advance(by: OpenDocument.outlineDelay)
        try await waitUntil { summary.tasks == TaskProgress(done: 1, total: 2) }
        let watch = app.services.summaries.beginWatching(summary)

        let second = await app.window(.folder(at: notes))
        await second.open("A.md")
        guard case .elsewhere = second.document?.content else {
            Issue.record("Expected the file to be open elsewhere")
            return
        }
        await second.closeOpenFile()
        await app.services.summaries.settled()
        #expect(summary.tasks == TaskProgress(done: 1, total: 2))
        watch.end()
        await second.deactivate()
        await first.deactivate()
    }

    private func changeOnDisk(_ tasks: String, in app: TestApp, until shown: @escaping @MainActor @Sendable () -> Bool) async throws {
        let file = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("A.md")
        try Data(("Plan. More.\n\n" + tasks).utf8).write(to: file)
        let sleepers = app.clock.pendingSleepers
        app.services.summaries.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: file), flags: [.modified])])
        await app.clock.waitForSleepers(sleepers + 1)
        app.clock.advance(by: .seconds(10))
        try await waitUntil(shown)
    }

    /// A row Markneat makes, renames, or moves shows its line at once, rather than holding one for a read or blanking it.
    @Test
    func newAndRenamedRowsShowTheirLinesAtOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Some words. More.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.readSummaries()

        try await window.rename("A.md", to: "B.md")
        let renamed = try #require(window.children(of: "").first { $0.name == "B.md" })
        #expect(window.summary(for: renamed)?.state == .text("Some words."))

        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        await window.load("")
        await window.transfer("B.md", into: "Archive", copying: false)
        let moved = try #require(window.children(of: "Archive").first { $0.name == "B.md" })
        #expect(window.summary(for: moved)?.state == .text("Some words."))

        // Moved out of a folder that's a link, its line is kept by where the link leads.
        let elsewhere = notes.deletingLastPathComponent().appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("Linked words. More.\n".utf8).write(to: elsewhere.appendingPathComponent("L.md"))
        try FileManager.default.createSymbolicLink(at: notes.appendingPathComponent("Linked"), withDestinationURL: elsewhere)
        await window.load("")
        window.setExpanded(true, folder: "Linked")
        await window.load("Linked")
        await window.readSummaries()
        await window.transfer("Linked/L.md", into: "", copying: false)
        let unlinked = try #require(window.children(of: "").first { $0.name == "L.md" })
        #expect(window.summary(for: unlinked)?.state == .text("Linked words."))

        await window.newFile(in: "")
        let made = try #require(window.children(of: "").first { $0.name == "Untitled.md" })
        #expect(window.summary(for: made)?.state == FileSummary.State.empty)
        await window.deactivate()
    }

    /// Renaming an iCloud workspace moves its folder, whose files' lines go with it.
    @Test
    func renamingAWorkspaceKeepsItsLines() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Some words. More.\n".utf8).write(to: notes.appendingPathComponent("A.md"))
        let window = await app.window(.internal(.notes))
        await window.readSummaries()

        #expect(window.renameICloudWorkspace(.notes, to: "Renamed") == nil)
        let moved = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("A.md")
        let node = FileTreeNode(
            url: moved, relativePath: "A.md", kind: .markdown, isSymbolicLink: false, isCycle: false, realPath: FileTreeLister.realPath(of: moved)
        )
        #expect(window.summary(for: node)?.state == .text("Some words."))
        await window.deactivate()
    }

    /// The title typed since the last save names the file, and the renamed row reads it, not the title before.
    @Test
    func anAutoNamedRowReadsWhatWasTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("Shopping\n\nMilk. Eggs.\n")
        document.editor.onTextChange?()
        await window.autoName()
        #expect(window.openFile == "Shopping.md")

        // The links' follow, which saves too, waits behind other work.
        let (gate, release) = AsyncStream<Void>.makeStream()
        let (started, begin) = AsyncStream<Void>.makeStream()
        let busy = Task { await window.serially { begin.yield(); for await _ in gate {} } }
        for await _ in started {
            break
        }
        document.editor.load("Weekly shopping\n\nMilk. Eggs.\n")
        document.editor.onTextChange?()
        let naming = Task { await window.autoName() }
        try await waitUntil { window.children(of: "").contains { $0.name == "Weekly shopping.md" } }
        let node = try #require(window.children(of: "").first { $0.name == "Weekly shopping.md" })
        let summary = try #require(window.summary(for: node))
        let watch = app.services.summaries.beginWatching(summary)
        await app.services.summaries.settled()
        #expect(summary.state == .text("Milk."))

        watch.end()
        release.finish()
        await busy.value
        await naming.value
        window.autoNameTimer?.cancel()
        await window.deactivate()
    }
}
