import Foundation
import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The sidebar's rows show their notes' tags (`WorkspaceTagIndex`), as the window keeps it current.
extension WorkspaceWindowModelTests {
    /// Writes `Trip.md`, tagged `travel`, into the Notes workspace, and opens a window on it once its tags are read.
    private func tripWindow(_ app: TestApp, sourceMode: Bool = true) async throws -> (WorkspaceWindowModel, URL) {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let trip = notes.appendingPathComponent("Trip.md")
        try Data("---\ntags: [travel]\n---\n\n# Trip\n".utf8).write(to: trip)
        let window = await app.window(.internal(.notes), sourceMode: sourceMode)
        let node = try #require(window.children(of: "").first { $0.name == "Trip.md" })
        let tags = try #require(window.tags(for: node))
        try await waitUntil { tags.tags == ["travel"] }
        return (window, trip)
    }

    private func tags(_ path: String, in window: WorkspaceWindowModel) throws -> [String] {
        try #require(window.tagIndex).tags(for: path).tags
    }

    @Test
    func aNoteChangedElsewhereShowsItsNewTags() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app)

        let shown = try #require(window.tagIndex).tags(for: "Trip.md")
        try Data("---\ntags: [travel, japan]\n---\n".utf8).write(to: trip)
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: trip), flags: [.modified])])
        try await waitUntil { shown.tags == ["travel", "japan"] }
        await window.deactivate()
    }

    @Test
    func theOpenNotesTagsShowAsTheyreTypedAndFromDiskOnceItCloses() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app, sourceMode: false)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        let shown = try #require(window.tagIndex).tags(for: "Trip.md")

        // Unsaved: the clock that would save it doesn't move.
        await settle(app) { session.edit { $0.editFrontMatter(.addTag("japan")) } }
        try await waitUntil { shown.tags == ["travel", "japan"] }

        // Written elsewhere meanwhile, then closed with its edits discarded: the disk's tags show.
        try Data("---\ntags: [beach]\n---\n".utf8).write(to: trip)
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: trip), flags: [.modified])])
        await window.discardUnsavedEdits(then: nil)
        try await waitUntil { shown.tags == ["beach"] }
        await window.deactivate()
    }

    /// Before any change on disk is heard of, which would read the note again.
    @Test
    func aRenamedOrMovedNoteKeepsItsTags() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await tripWindow(app)

        try await window.rename("Trip.md", to: "Japan.md")
        #expect(try tags("Japan.md", in: window) == ["travel"])
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: false)
        await window.load("")
        await window.transfer("Japan.md", into: "Archive", copying: false)
        #expect(try tags("Archive/Japan.md", in: window) == ["travel"])
        await window.deactivate()
    }

    @Test
    func theOpenNotesTypedTagsFollowItMovedByAnotherApp() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app, sourceMode: false)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        let shown = try #require(window.tagIndex).tags(for: "Trip.md")
        await settle(app) { session.edit { $0.editFrontMatter(.addTag("japan")) } }
        try await waitUntil { shown.tags == ["travel", "japan"] }

        try CoordinatedFiles.move(trip, to: trip.deletingLastPathComponent().appendingPathComponent("Japan.md"))
        try await waitUntil { window.openFile == "Japan.md" }
        #expect(try tags("Japan.md", in: window) == ["travel", "japan"])
        await window.deactivate()
    }

    @Test
    func tagsKeptAtCloseShowAsTheWindowNextLists() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (first, _) = try await tripWindow(app)
        await first.deactivate()

        // Kept with the note's stamp, so the next window never reads it again: what it shows came from the cache.
        let cache = app.profile.tagIndexURL(for: .internal(.notes))
        let kept = try String(contentsOf: cache, encoding: .utf8)
        try Data(kept.replacingOccurrences(of: "\"travel\"", with: "\"cached\"").utf8).write(to: cache)
        let second = await app.window(.internal(.notes))
        #expect(try tags("Trip.md", in: second) == ["cached"])
        await second.deactivate()
    }

    @Test
    func aMovedFolderWorkspaceKeepsItsTagCache() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let before = try folder.folder("Before")
        try Data("---\ntags: [travel]\n---\n".utf8).write(to: before.appendingPathComponent("Trip.md"))
        let workspace = WorkspaceRef.folder(at: before)
        let first = await app.window(workspace)
        let shown = try #require(first.tagIndex).tags(for: "Trip.md")
        try await waitUntil { shown.tags == ["travel"] }
        await first.deactivate()

        let after = folder.url.appendingPathComponent("After")
        try FileManager.default.moveItem(at: before, to: after)
        let moved = WorkspaceWindowModel(workspace: workspace, services: app.services, editor: app.editor)
        await moved.activate()?.value
        #expect(moved.workspace == .folder(at: after))
        #expect(FileManager.default.fileExists(atPath: app.profile.tagIndexURL(for: .folder(at: after)).path))
        await moved.deactivate()
    }

    @Test
    func tagsReadAreKeptAsTheAppQuits() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, _) = try await tripWindow(app)

        #expect(await app.mac.prepareToQuit())
        let cache = try String(contentsOf: app.profile.tagIndexURL(for: .internal(.notes)), encoding: .utf8)
        #expect(cache.contains("\"travel\""))
        await window.deactivate()
    }

    /// The new index loads only once the old one has written what it read: the note, unreadable now, can't be read again.
    @Test
    func renamingTheWorkspaceKeepsTheTagsReadSinceTheLastWrite() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app)
        let old = try #require(window.tagIndex)
        let shown = old.tags(for: "Trip.md")
        try Data("---\ntags: [beach]\n---\n".utf8).write(to: trip)
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: trip), flags: [.modified])])
        try await waitUntil { shown.tags == ["beach"] }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: trip.path)

        #expect(window.renameICloudWorkspace(.notes, to: "Renamed") == nil)
        try await waitUntil { window.tagIndex !== old }
        let renamed = try #require(window.tagIndex).tags(for: "Trip.md")
        try await waitUntil { renamed.tags == ["beach"] }
        await window.deactivate()
    }

    @Test
    func aForgottenWorkspacesWindowLeavesNoTagsBehind() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app)
        let cache = app.profile.tagIndexURL(for: .internal(.notes))
        await window.flushTags()
        #expect(FileManager.default.fileExists(atPath: cache.path))
        // A change left to write.
        let shown = try #require(window.tagIndex).tags(for: "Trip.md")
        try Data("---\ntags: [beach]\n---\n".utf8).write(to: trip)
        window.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: trip), flags: [.modified])])
        try await waitUntil { shown.tags == ["beach"] }

        app.services.forget(.internal(.notes))
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        await window.deactivate()
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    /// Unlocked or not, its row says nothing of its text.
    @Test
    func aNoteLockedWhileOpenShowsNoTagsTasksOrSummary() async throws {
        let keys = NoteKeyring()
        let app = TestApp(storage: FileSystemDocumentStorage(keys: keys))
        defer { app.cleanUp() }
        let (window, trip) = try await tripWindow(app, sourceMode: false)
        try Data("---\ntags: [travel]\n---\n\nPlan. More.\n\n- [ ] One\n".utf8).write(to: trip)
        let node = try #require(window.children(of: "").first { $0.name == "Trip.md" })
        let summary = try #require(window.summary(for: node))
        let watch = app.services.summaries.beginWatching(summary)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready && summary.state == .text("Plan.") && summary.tasks == TaskProgress(done: 0, total: 1) }

        let key = try await NoteKey.derive(from: "password", parameters: .random())
        keys.add(key)
        try await FileWork.offMain { try MarkdownFileStore.lock(trip, with: key) }
        await session.checkDisk()
        #expect(session.phase == .ready)
        let document = try #require(window.document)
        #expect(document.renderedEditor.noteKey?() == key)
        #expect(document.editor.noteKey?() == key)
        try await waitUntil { summary.state == .empty && summary.tasks == .none }
        #expect(try tags("Trip.md", in: window).isEmpty)

        // The title goes to the window with the tags.
        await settle(app) { session.edit { $0.editFrontMatter(.addField(name: "title", value: "Japan")) } }
        try await waitUntil { window.title == "Japan" }
        #expect(try tags("Trip.md", in: window).isEmpty)

        await window.closeOpenFile()
        await window.open("Trip.md")
        try await waitUntil { window.title == "Japan" }
        #expect(try tags("Trip.md", in: window).isEmpty)
        #expect(summary.tasks == .none)
        await window.deactivate()
        await app.services.summaries.settled()
        #expect(summary.state == .empty)
        #expect(summary.tasks == .none)
        watch.end()
    }
}
