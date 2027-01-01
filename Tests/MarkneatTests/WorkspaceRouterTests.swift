import Foundation
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import MarkneatWidgetData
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
    func aMissingFolderOpenedAgainShowsInItsWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let parent = try TemporaryFolder()
        defer { parent.cleanUp() }
        let missing = parent.url.appendingPathComponent("Docs", isDirectory: true)
        let window = await app.window(.folder(at: missing))
        #expect(window.root == nil)
        var kept: WorkspaceRef?
        window.onWorkspaceChange = { kept = $0 }

        let file = try parent.write("# A\n", to: "Docs/a.md")
        app.services.router.open([file])

        try await waitUntil { window.openFile == "a.md" }
        #expect(app.opened.workspaces.isEmpty)
        // Equal to the one before, but for the bookmark.
        guard case .folder(let location) = kept else {
            Issue.record("The window told nobody of the new bookmark")
            return
        }
        #expect(!location.bookmark.isEmpty)
        #expect(app.services.recents.folders.map(\.bookmark) == [location.bookmark])
        await window.deactivate()
    }

    @Test
    func theOldPlaceOfAWindowsFolderIsFreeOnceItFollowed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let parent = try TemporaryFolder()
        defer { parent.cleanUp() }
        let old = WorkspaceRef.folder(at: try parent.folder("Docs"))
        let router = app.services.router
        #expect(router.workspace(forWindow: old) == old)
        try FileManager.default.moveItem(at: parent.url.appendingPathComponent("Docs"), to: parent.url.appendingPathComponent("Moved"))

        let window = await app.window(old)
        #expect(window.workspace != old)

        #expect(router.workspace(forWindow: old) == old)
        await window.deactivate()
    }

    /// It may be back since, and nothing lists it again until something is made in it.
    @Test
    func aFolderThatCouldNotBeListedStillTakesNewNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder.url.path)
        let window = await app.window(.folder(at: folder.url))
        #expect(window.rootUnreadable)
        #expect(window.reachesFolder)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path)

        await window.newFile()

        #expect(!window.rootUnreadable)
        await window.deactivate()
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
        #expect(services.router.takePendingRequest(for: .internal(.notes)) == .select("Welcome.md"))
        #expect(services.router.takePendingRequest(for: .internal(.notes)) == nil)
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
        #expect(app.services.router.takePendingRequest(for: .folder(at: folder.url)) == .openAlone("Note.md"))
        // The next launch reopens what this one opened, not the windows from before.
        #expect(app.services.restoreSet.windows.isEmpty)
        let window = await app.window(.folder(at: folder.url))
        #expect(app.services.restoreSet.windows == [.folder(at: folder.url)])
        await window.deactivate()
    }

    @Test
    func aFileOpenedByItselfShowsWithoutTheSidebarEachTime() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("", to: "Note.md")
        let workspace = WorkspaceRef.folder(at: folder.url)

        app.services.router.open([file])
        let first = await app.window(workspace)
        #expect(first.columnVisibility == .detailOnly)
        #expect(first.openFile == "Note.md")
        first.columnVisibility = .all
        await first.deactivate()
        #expect(app.services.workspaceState.state(for: workspace).showsSidebar)

        app.services.router.open([file])
        let second = await app.window(workspace)
        #expect(second.columnVisibility == .detailOnly)
        #expect(!app.services.workspaceState.state(for: workspace).showsSidebar)
        await second.deactivate()
    }

    @Test
    func aFileInAnOpenOrICloudWorkspaceKeepsItsSidebar() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("", to: "Docs/Note.md")
        let window = await app.window(.folder(at: folder.url))

        app.services.router.open([file])
        try await waitUntil { window.openFile == "Docs/Note.md" }
        #expect(window.columnVisibility == .all)
        let welcome = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent("Welcome.md")
        app.services.router.open([welcome])
        #expect(app.services.router.takePendingRequest(for: .internal(.notes)) == .select("Welcome.md"))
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

    @Test
    func aWidgetsNoteLinkOpensItsNoteInsteadOfTheLastWindows() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        app.services.recents.noteOpened(.folder(at: folder.url))
        app.services.restoreSet.windowOpened(.internal(.notes))
        let router = app.services.router
        router.linkScheme = "markneat-test"

        router.open([link(.open(workspace: WorkspaceStateStore.key(for: .folder(at: folder.url)), path: "Trips/Plan.md"))])
        router.restoreWindows()
        #expect(app.opened.workspaces == [.folder(at: folder.url)])
        #expect(router.takePendingRequest(for: .folder(at: folder.url)) == .select("Trips/Plan.md"))
    }

    @Test
    func aWidgetsNewNoteLinkStartsANoteAtTheRootOfAClosedWorkspace() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notesWithPlanInTrips(app)
        app.services.router.linkScheme = "markneat-test"

        app.services.router.openLink(link(.new(workspace: WorkspaceStateStore.key(for: .internal(.notes)))))
        #expect(app.opened.workspaces == [.internal(.notes)])
        let window = await app.window(.internal(.notes))
        #expect(window.openFile == "Untitled.md")
        // The note the window last showed never opened.
        #expect(!window.isExpanded("Trips"))
        await window.deactivate()
    }

    @Test
    func aWidgetsNoteLinkFollowsAFolderThatMoved() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let old = folder.url.appendingPathComponent("Trips")
        let moved = folder.url.appendingPathComponent("Travel")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        app.services.recents.noteOpened(.folder(at: old))
        let key = WorkspaceStateStore.key(for: .folder(at: old))
        try FileManager.default.moveItem(at: old, to: moved)
        app.services.router.linkScheme = "markneat-test"

        app.services.router.openLink(link(.open(workspace: key, path: "Plan.md")))
        #expect(app.opened.workspaces == [.folder(at: moved)])
        #expect(app.services.router.takePendingRequest(for: .folder(at: moved)) == .select("Plan.md"))
    }

    @Test
    func aWidgetsNewNoteLinkWaitsForAWindowStillListingItsRoot() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notesWithPlanInTrips(app)
        app.services.router.linkScheme = "markneat-test"
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)

        let listing = window.activate()
        app.services.router.openLink(link(.new(workspace: nil)))
        await listing?.value
        await window.showing?.value
        #expect(window.openFile == "Untitled.md")
        await window.deactivate()
    }

    @Test
    func aWidgetsNewNoteLinkStartsANoteAtTheRootOfAnOpenWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notesWithPlanInTrips(app)
        let window = await app.window(.internal(.notes))
        #expect(window.openFile == "Trips/Plan.md")
        app.opened.workspaces = []
        app.services.router.linkScheme = "markneat-test"

        app.services.router.openLink(link(.new(workspace: nil)))
        await window.showing?.value
        #expect(window.openFile == "Untitled.md")
        #expect(app.opened.workspaces.isEmpty)
        await window.deactivate()
    }

    /// The note the window last showed opens behind the sheet, so Cancel doesn't leave the window empty.
    @Test
    func aNewICloudWorkspaceIsNamedInTheLastUsedOnesWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notesWithPlanInTrips(app)

        app.services.router.newICloudWorkspace()
        #expect(app.opened.workspaces == [.internal(.notes)])
        let window = await app.window(.internal(.notes))
        #expect(window.sheet == .newICloudWorkspace)
        #expect(window.openFile == "Trips/Plan.md")
        await window.deactivate()
    }

    @Test(arguments: [nil, WorkspaceSheet.setNotesPassword])
    func aNewICloudWorkspaceIsNamedInTheLastUsedOnesOpenWindowUnlessASheetIsUp(shown: WorkspaceSheet?) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let notes = await app.window(.internal(.notes))
        let window = await app.window(.internal(work.id))
        app.opened.workspaces = []
        window.sheet = shown

        app.services.router.newICloudWorkspace()
        await window.showing?.value
        #expect(window.sheet == shown ?? .newICloudWorkspace)
        #expect(notes.sheet == nil)
        #expect(app.opened.workspaces.isEmpty)
        await notes.deactivate()
        await window.deactivate()
    }

    @Test
    func widgetLinksReachOnlyKnownWorkspacesAndTheirNotes() throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let router = app.services.router
        router.linkScheme = "markneat-test"

        router.openLink(link(.open(workspace: WorkspaceStateStore.key(for: .folder(at: folder.url)), path: "Plan.md")))
        router.openLink(link(.open(workspace: WorkspaceStateStore.key(for: .internal(.notes)), path: "Library/secrets.plist")))
        router.openLink(try #require(URL(string: "other://open?workspace=internal:notes&path=Welcome.md")))
        #expect(app.opened.workspaces == [.internal(.notes), .internal(.notes)])
        #expect(router.takePendingRequest(for: .internal(.notes)) == nil)
    }

    /// Notes, its window last showing `Trips/Plan.md`: where ⌘N would put a new note, and what a window reopens.
    private func notesWithPlanInTrips(_ app: TestApp) throws {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data().write(to: notes.appendingPathComponent("Trips/Plan.md"))
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Trips/Plan.md" }
    }

    private func link(_ link: WidgetLink) -> URL {
        link.url(scheme: "markneat-test")
    }
}
