import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A note that may crash the app as it shows isn't opened again at the next launch.
extension WorkspaceWindowModelTests {
    private func isOpening(in app: TestApp) -> Bool {
        app.services.workspaceState.state(for: .internal(.notes)).isOpening
    }

    /// What a launch after a crash finds: only what was written.
    private func relaunched(_ app: TestApp) throws -> WorkspaceViewState {
        WorkspaceStateStore(fileURL: app.profile.workspaceStateURL).state(for: .internal(.notes))
    }

    /// However the launch after that ends.
    @Test(arguments: Leaving.allCases)
    func aNoteThatCrashedTheAppAsItOpenedIsntOpenedAgain(_ leaving: Leaving) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .seconds(600)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let state = try relaunched(app)
        #expect(state.selectedFile == "Welcome.md" && state.isOpening)
        await window.deactivate()

        app.services.workspaceState.update(.internal(.notes)) { $0 = state }
        let next = await app.window(.internal(.notes))
        #expect(next.openFile == nil)
        #expect(next.children(of: "").map(\.name) == ["Welcome.md"])
        await leave(next, leaving)
        #expect(try relaunched(app).isOpening)
        app.services.lifecycle.enterForeground()
        let last = await app.window(.internal(.notes))
        #expect(last.openFile == nil)
        // By hand, it still opens.
        await last.open("Welcome.md")
        #expect(last.openFile == "Welcome.md")
        await last.deactivate()
    }

    @Test
    func aNoteShownForAWhileIsOpenedAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .zero
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        try await waitUntil { !isOpening(in: app) }
        #expect(try relaunched(app).selectedFile == "Welcome.md")
        #expect(try !relaunched(app).isOpening)
        await window.deactivate()
    }

    enum Leaving: CaseIterable {
        case quits, goesToBackground, closesWindow
    }

    private func leave(_ window: WorkspaceWindowModel, _ leaving: Leaving) async {
        switch leaving {
        case .quits: _ = await window.services.lifecycle.saveEverything()
        case .goesToBackground: await window.services.lifecycle.enterBackground()
        case .closesWindow: await window.deactivate()
        }
    }

    /// The app still answers, however soon that is.
    @Test(arguments: Leaving.allCases)
    func aNoteLeftAsItOpensIsOpenedAgain(_ leaving: Leaving) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .seconds(600)
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        #expect(isOpening(in: app))
        await leave(window, leaving)
        let state = try relaunched(app)
        #expect(state.selectedFile == "Welcome.md" && !state.isOpening)
        await window.deactivate()
    }

    /// A push launches the app in the background, which iOS may end before the note was in sight.
    @Test
    func aNoteNobodySawIsOpenedAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .seconds(600)
        app.services.workspaceState.fileOpened("Welcome.md", in: .internal(.notes))
        app.services.lifecycle.stopFollowingFiles()
        let window = await app.window(.internal(.notes))
        #expect(window.openFile == "Welcome.md")
        #expect(try !relaunched(app).isOpening)
        app.services.lifecycle.enterForeground()
        #expect(try relaunched(app).isOpening, "It's drawn only now")
        await window.deactivate()
    }

    /// As a window swiped away on iPad, while another brings the app back.
    @Test
    func aNoteOfAWindowClosingAsTheAppReturnsIsOpenedAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        await app.services.lifecycle.enterBackground()
        let closing = Task.immediate { await window.deactivate() }
        app.services.lifecycle.enterForeground()
        await closing.value
        #expect(try !relaunched(app).isOpening)
    }

    @Test
    func aNoteShownAgainForAWhileIsOpenedAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .zero
        app.services.workspaceState.fileOpened("Welcome.md", in: .internal(.notes))
        app.services.lifecycle.stopFollowingFiles()
        let window = await app.window(.internal(.notes))
        app.services.lifecycle.enterForeground()
        #expect(isOpening(in: app))
        try await waitUntil { !isOpening(in: app) }
        await window.deactivate()
    }

    @Test(arguments: [Leaving.quits, .goesToBackground])
    func aNoteOpenedAsTheAppLeavesIsOpenedAgain(_ leaving: Leaving) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.noteShowingDelay = .seconds(600)
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Next\n".utf8).write(to: folder.appendingPathComponent("Next.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Welcome, edited\n")
        document.editor.onTextChange?()
        let opening = Task { await window.open("Next.md") }
        await Task.yield()
        await leave(window, leaving)
        let state = try relaunched(app)
        #expect(state.selectedFile != nil && !state.isOpening)
        await opening.value
        await window.deactivate()
    }
}
