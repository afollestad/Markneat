import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

@MainActor
struct WorkspaceRouterTests {
    @Test
    func filesAndFoldersOpenWhereTheyBelong() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("# A\n", to: "Docs/a.md")
        let docs = file.deletingLastPathComponent()
        let router = app.services.router

        #expect(router.destination(for: file) == (.folder(at: docs), "a.md"))
        #expect(router.destination(for: docs) == (.folder(at: docs), nil))
        let welcome = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Welcome.md")
        #expect(router.destination(for: welcome) == (.internal(.notes), "Welcome.md"))

        // Inside a workspace with a window open, a nested file is revealed there rather than opening its own folder.
        let window = await app.window(.folder(at: folder.url))
        let nested = try folder.write("", to: "Docs/Deeper/b.md")
        #expect(router.destination(for: nested) == (window.workspace, "Docs/Deeper/b.md"))
    }

    @Test
    func requestsWaitForTheWindowOpener() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MacServices(
            profile: profile, system: FakeSystem(), clock: ManualClock(), monitorFactory: { _, _ in nil }, summarizer: UnavailableSummarizer()
        ).services
        services.router.show(.internal(.notes), selecting: "Welcome.md")
        services.router.show(.internal(.notes))
        var opened: [WorkspaceRef] = []

        services.router.attach { opened.append($0) }
        #expect(opened == [.internal(.notes)])
        #expect(services.router.takePendingSelection(for: .internal(.notes)) == "Welcome.md")
        #expect(services.router.takePendingSelection(for: .internal(.notes)) == nil)
    }

    @Test
    func launchRestoresTheLastWindowsUnlessSomethingWasOpened() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        app.services.restoreSet.windowOpened(.folder(at: folder.url))
        app.services.restoreSet.windowOpened(.folder(FolderLocation(path: "/nonexistent/Gone", bookmark: Data())))

        app.services.router.restoreWindows()
        #expect(app.opened.workspaces == [.folder(at: folder.url)])
    }

    @Test
    func aWindowShowsAWorkspaceNoOtherWindowShows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let router = app.services.router
        let work = try app.services.workspaces.create(named: "Work")
        let gone = WorkspaceRef.internal(WorkspaceID(rawValue: "gone"))
        #expect(router.workspace(forWindow: gone) == .internal(.notes))
        // Restored beside it, before either window is up.
        #expect(router.workspace(forWindow: .internal(.notes)) == .internal(work.id))
        #expect(router.workspace(forWindow: nil) == nil)

        let notes = await app.window(.internal(.notes))
        let other = await app.window(.internal(work.id))
        #expect(router.workspace(forWindow: .internal(work.id)) == nil)
        await notes.deactivate()
        await other.deactivate()
    }

    @Test
    func launchWithNothingToRestoreOpensTheLastICloudWorkspace() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        app.services.workspaces.markUsed(work.id)

        app.services.router.restoreWindows()
        #expect(app.opened.workspaces == [.internal(work.id)])
    }

    @Test
    func coldOpenFromFinderShowsOnlyWhatWasOpened() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        app.services.restoreSet.windowOpened(.internal(.notes))
        let file = try folder.write("", to: "Note.md")

        app.services.router.open([file])
        app.services.router.restoreWindows()
        #expect(app.opened.workspaces == [.folder(at: folder.url)])
        #expect(app.services.router.takePendingSelection(for: .folder(at: folder.url)) == "Note.md")
        // The next launch reopens what this one opened, not the windows from before.
        #expect(app.services.restoreSet.windows.isEmpty)
        let window = await app.window(.folder(at: folder.url))
        #expect(app.services.restoreSet.windows == [.folder(at: folder.url)])
        await window.deactivate()
    }

    @Test
    func showingAnOpenWorkspaceRevealsTheFileInItsWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        app.opened.workspaces = []

        app.services.router.show(.internal(.notes), selecting: "Welcome.md")
        try await waitUntil { window.openFile == "Welcome.md" }
        #expect(app.opened.workspaces.isEmpty)
        await window.deactivate()
    }
}
