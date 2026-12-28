import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A window closed during a file operation, which stays registered until that ends (`WindowDirectory.beginClosing(_:)`).
@MainActor
struct ClosingWindowTests {
    private let notes = WorkspaceRef.internal(.notes)

    @Test
    func aNoteOpensInANewWindowWhileItsWindowStillCloses() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let closing = await app.window(notes)
        let finish = close(closing)

        app.services.router.show(notes, selecting: "Welcome.md")
        #expect(app.opened.workspaces == [notes])
        #expect(app.services.router.workspace(forWindow: notes) == notes)
        let window = await app.window(notes)
        #expect(window.openFile == "Welcome.md")
        #expect(app.services.windows.models.contains { $0 === closing }, "Quitting and locking wait for it")

        await finish()
        #expect(app.services.windows.models.map(ObjectIdentifier.init) == [ObjectIdentifier(window)])
        #expect(app.services.restoreSet.windows == [notes])
        #expect(window.openFile == "Welcome.md")
        await window.deactivate()
        #expect(app.services.restoreSet.windows.isEmpty)
    }

    /// Quitting meanwhile, the next launch doesn't bring it back.
    @Test
    func aWindowStillClosingIsNoLongerReopened() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let closing = await app.window(notes)
        let finish = close(closing)
        #expect(app.services.restoreSet.windows.isEmpty)
        await finish()
    }

    /// The new window comes up before the folder moves, or once it has but before its other notes' pins follow.
    @Test(arguments: [true, false])
    func theNewWindowShowsTheLastNoteAndPinsWhereAMoveTookThem(movedFirst: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let workspace = WorkspaceRef.folder(at: folder.url)
        let trips = try await closeMovingTrips(in: folder, app)
        if movedFirst {
            try await trips.land()
        }

        let window = await app.window(workspace)
        await window.checkMarkedFiles()?.value
        #expect(window.openFile == nil, "It waits for the window that has it")
        #expect(app.services.workspaceState.state(for: workspace).pinnedFiles == ["Trips/Log.md"])
        if !movedFirst {
            try await trips.land()
        }
        await trips.finish()
        try await waitUntil { window.openFile == "Archive/Trips/Plan.md" }
        #expect(window.pinnedPaths == ["Archive/Trips/Log.md"])
        #expect(window.document?.session != nil)
        await window.deactivate()
    }

    /// Asked for by name where it was, it follows the move too, leaving the selection where the person went meanwhile.
    @Test(arguments: [nil, "Work"])
    func aNoteTheClosingWindowMovesOpensWhereItLands(picked: String?) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let workspace = WorkspaceRef.folder(at: folder.url)
        let trips = try await closeMovingTrips(in: folder, app)

        app.services.router.show(workspace, selecting: "Trips/Plan.md")
        let window = await app.window(workspace)
        #expect(window.openFile == "Trips/Plan.md")
        #expect(window.document?.session == nil)
        if let picked {
            window.select(picked)
        }
        try await trips.land()
        // Show, on the pane saying another window has it, which mustn't look for it where it was.
        window.showOwningWindow()
        for _ in 0..<5 {
            await Task.yield()
        }
        await trips.finish()
        await window.showing?.value
        #expect(window.openFile == "Archive/Trips/Plan.md")
        #expect(window.document?.session != nil)
        #expect(window.selectedPath == picked ?? "Archive/Trips/Plan.md")
        await window.deactivate()
    }

    /// The last note doesn't take the selection from what was picked meanwhile; the pins and open folders still follow.
    @Test
    func aFolderPickedMeanwhileStaysSelected() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let workspace = WorkspaceRef.folder(at: folder.url)
        let trips = try await closeMovingTrips(in: folder, app)
        try await trips.land()

        let window = await app.window(workspace)
        window.select("Archive")
        // The store follows the move before the links do.
        app.services.workspaceState.itemMoved(from: "Trips", to: "Archive/Trips", in: workspace)
        window.setExpanded(true, folder: "Work")
        #expect(app.services.workspaceState.state(for: workspace).expandedFolders == ["Work", "Archive/Trips"])
        await trips.finish()
        await window.showing?.value
        #expect(window.selectedPath == "Archive")
        #expect(window.openFile == nil)
        #expect(window.pinnedPaths == ["Archive/Trips/Log.md"])
        #expect(window.expandedFolders.isSuperset(of: ["Work", "Archive/Trips"]))
        #expect(!window.expandedFolders.contains("Trips"))
        #expect(app.services.workspaceState.state(for: workspace).expandedFolders == window.expandedFolders)
        await window.deactivate()
    }

    @Test(arguments: [true, false])
    func theLastNoteDoesntInterruptTypingInTheList(renaming: Bool) async {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.workspaceState.update(notes) { $0.selectedFile = "Welcome.md" }
        let closing = await app.window(notes)
        let finish = close(closing)

        let window = await app.window(notes)
        if renaming {
            window.beginRename("Welcome.md")
        } else {
            window.searchQuery = "Plan"
        }
        await finish()
        await window.showing?.value
        #expect(window.openFile == nil)
        await window.deactivate()
    }

    /// Asked for by name, a note the closing window still has opens once that lets it go; there's no window to show.
    @Test
    func aNoteTheClosingWindowHasOpensOnceItLetsGo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.workspaceState.update(notes) { $0.selectedFile = "Welcome.md" }
        let closing = await app.window(notes)
        let shown = FakeWindow()
        app.services.windows.attach(shown, to: closing)
        let finish = close(closing)

        app.services.router.show(notes, selecting: "Welcome.md")
        let window = await app.window(notes)
        #expect(window.openFile == "Welcome.md")
        #expect(window.document?.session == nil)
        window.showOwningWindow()
        await finish()
        try await waitUntil { window.document?.session != nil }
        #expect(shown.timesForward == 0)
        await window.deactivate()
    }

    /// Picked with no row selected, as the iPhone's list leaves it, a note isn't shown again in place of what's there.
    @Test
    func aNotePickedMeanwhileStaysOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plan\n".utf8).write(to: root.appendingPathComponent("Plan.md"))
        app.services.workspaceState.update(notes) { $0.selectedFile = "Welcome.md" }
        let closing = await app.window(notes)
        let finish = close(closing)

        let window = await app.window(notes)
        await window.open("Plan.md")
        app.services.workspaceState.openFileShown(in: notes)
        await finish()
        await window.showing?.value
        #expect(window.openFile == "Plan.md")
        #expect(window.selectedPath == nil)
        await window.deactivate()
    }

    /// Beside its replacement, a closing window is no place of its own to move things to, nor another folder to look
    /// for locked notes in.
    @Test
    func aFolderReopenedMeanwhileIsListedOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let workspace = WorkspaceRef.folder(at: folder.url)
        let other = await app.window(notes)
        let closing = await app.window(workspace)
        let finish = close(closing)
        #expect(other.workspaceDestinations.isEmpty)

        let window = await app.window(workspace)
        #expect(other.workspaceDestinations.map(\.place) == [.workspace(workspace)])
        #expect(app.services.notes.workspaceFolders().filter { $0.workspace == workspace }.count == 1)
        await finish()
        await window.deactivate()
        await other.deactivate()
    }

    /// Sync and deleting take a workspace's folder only once every window has let go of its notes.
    @Test
    func aWorkspaceStaysWhileAClosingWindowHasANote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let root = try #require(app.services.workspaces.directory(for: work.id))
        for name in ["Plan.md", "Log.md"] {
            try Data("# Text\n".utf8).write(to: root.appendingPathComponent(name))
        }
        app.services.workspaceState.update(.internal(work.id)) { $0.selectedFile = "Plan.md" }
        let closing = await app.window(.internal(work.id))
        #expect(closing.openFile == "Plan.md")
        let finish = close(closing)
        let window = await app.window(.internal(work.id))
        await window.open("Log.md")

        let host = AppSyncHost(services: app.services)
        #expect(await !host.releaseWorkspace(work.id))
        await window.deleteICloudWorkspace(work.id)
        #expect(app.services.workspaces.workspace(work.id) != nil)
        #expect(window.error?.title == "Couldn't Delete the Workspace")
        #expect(window.openFile == "Log.md", "Nothing went, so nothing closed")

        await finish()
        await window.showing?.value
        #expect(await host.releaseWorkspace(work.id))
        #expect(window.openFile == nil)
        await window.deleteICloudWorkspace(work.id)
        #expect(app.services.workspaces.workspace(work.id) == nil)
        #expect(app.opened.workspaces == [notes])
        await window.deactivate()
    }

    /// Or it would write them again once the workspace is gone.
    @Test
    func aClosingWindowDropsAForgottenWorkspacesTags() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let closing = await app.window(notes)
        let finish = close(closing)
        #expect(closing.tagIndex != nil)
        app.services.forget(notes)
        #expect(closing.tagIndex == nil)
        await finish()
        #expect(!FileManager.default.fileExists(atPath: app.profile.tagIndexURL(for: notes).path))
    }

    /// Or it would write them again as it ends, unsealed.
    @Test
    func aClosingWindowForgetsTheTagsOfANoteLockedElsewhere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        let secret = root.appendingPathComponent("Secret.md")
        try Data("---\ntags: [plans]\n---\n\nPIN 1234\n".utf8).write(to: secret)
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.catchingUp?.value
        let closing = await app.window(notes)
        let tags = try #require(closing.tagIndex?.tags(for: "Secret.md"))
        try await waitUntil { tags.tags == ["plans"] }
        let finish = close(closing)
        let window = await app.window(notes)

        let key = try #require(app.services.notes.key)
        try await FileWork.offMain { try MarkdownFileStore.lock(secret, with: key) }
        AppSyncHost(services: app.services).noteLocked(at: "Secret.md", in: .notes)
        try await waitUntil { tags.tags.isEmpty }
        await finish()
        #expect(TagIndexStore(url: app.profile.tagIndexURL(for: notes)).load().allSatisfy { $0.path != "Secret.md" || $0.tags.isEmpty })
        await window.deactivate()
    }

    /// On the iPhone, every workspace shows in the one window.
    @Test
    func aShareLinkSuggestsTheWorkspaceShownNotTheOneClosing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let receiving = ICloudSyncModelTests()
        app.services.iCloud = receiving.model(app, sync: WorkspaceSync.stubbed(for: app))
        let work = try app.services.workspaces.create(named: "Work")
        let screen = StandInMainWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        screen.isMain = true
        let closing = await app.window(notes)
        app.services.windows.attach(screen, to: closing)
        let finish = close(closing)
        let window = await app.window(.internal(work.id))
        app.services.windows.attach(screen, to: window)

        await app.services.router.receive(receiving.invitation(), system: app.system)
        #expect(app.system.workspaceQuestions.map(\.suggested) == [work.id])
        await finish()
        await window.deactivate()
    }

    // MARK: - Helpers

    /// Closes a window on `folder` as it moves `Trips`, with the open `Plan.md` and the pinned `Log.md`, into `Archive`.
    private func closeMovingTrips(in folder: TemporaryFolder, _ app: TestApp) async throws -> MovingTrips {
        let (old, new) = (folder.url.appendingPathComponent("Trips"), folder.url.appendingPathComponent("Archive/Trips"))
        for file in ["Trips/Plan.md", "Trips/Log.md", "Archive/Old.md", "Work/Tasks.md"] {
            try folder.write("# Text\n", to: file)
        }
        let workspace = WorkspaceRef.folder(at: folder.url)
        app.services.workspaceState.update(workspace) { $0.selectedFile = "Trips/Plan.md" }
        app.services.workspaceState.setPinned(true, "Trips/Log.md", in: workspace)
        let window = await app.window(workspace)
        #expect(window.openFile == "Trips/Plan.md")
        window.renamingFrom.insert("Trips")
        let finish = close(window) {
            await window.landedHere("Trips", at: "Archive/Trips", copying: false)
            window.renamingFrom.remove("Trips")
        }
        return MovingTrips(land: {
            try await FileWork.offMain { try CoordinatedFiles.move(old, to: new) }
            try await waitUntil { window.openFile == "Archive/Trips/Plan.md" }
        }, finish: finish)
    }

    /// Closes `window` during a file operation, which does `last` and ends as what's returned is called; that returns once
    /// the window has closed.
    private func close(_ window: WorkspaceWindowModel, ending last: @escaping () async -> Void = {}) -> () async -> Void {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let busy = Task.immediate {
            await window.serially {
                for await _ in gate {}
                await last()
            }
        }
        let closing = Task.immediate { await window.deactivate() }
        return {
            release.finish()
            await busy.value
            await closing.value
        }
    }
}

private struct MovingTrips {
    /// The folder reaches `Archive`, its links and pins still to follow.
    let land: () async throws -> Void
    let finish: () async -> Void
}

private final class FakeWindow: AppWindow {
    var timesForward = 0

    func bringForward() {
        timesForward += 1
    }

    func close() {}
}
