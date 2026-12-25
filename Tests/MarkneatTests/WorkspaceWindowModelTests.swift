import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WorkspaceWindowModelTests {
    @Test
    func activatingListsTheSidebarAndReopensTheLastFile() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Welcome.md" }

        let window = await app.window(.internal(.notes))
        #expect(window.children(of: "").map(\.name) == ["Welcome.md"])
        #expect(window.openFile == "Welcome.md")
        #expect(app.services.restoreSet.windows == [.internal(.notes)])
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        #expect(document.editor.currentText() == WelcomeTemplate.markdown)
        await window.deactivate()
        #expect(app.services.sessions.sessions.isEmpty)
    }

    @Test
    func newFilesGoWhereTheSidebarPoints() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips/Japan"), withIntermediateDirectories: true)
        try Data().write(to: notes.appendingPathComponent("Trips/Plan.md"))
        let window = await app.window(.internal(.notes))

        #expect(window.targetFolder == "")
        await window.reveal("Trips/Plan.md").value
        #expect(window.targetFolder == "Trips")
        window.select("Trips/Japan")
        #expect(window.targetFolder == "Trips/Japan")

        await window.newFile()
        #expect(window.openFile == "Trips/Japan/Untitled.md")
        #expect(window.selectedPath == "Trips/Japan/Untitled.md")
        #expect(window.isExpanded("Trips/Japan"))
        #expect(app.services.workspaceState.isAutoNamed("Trips/Japan/Untitled.md", in: .internal(.notes)))
        #expect(window.children(of: "Trips/Japan").map(\.name) == ["Untitled.md"])
        await window.deactivate()
    }

    @Test
    func newFileTakesItsNameFromItsFirstLineUntilRenamedByHand() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        type("# Trip Plans\n", into: document)
        await app.clock.waitForSleepers(2)
        app.clock.advance(by: .seconds(1))
        try await waitUntil { window.openFile == "Trip Plans.md" }
        #expect(app.services.workspaceState.isAutoNamed("Trip Plans.md", in: .internal(.notes)))
        try await waitUntil { document.session?.url.lastPathComponent == "Trip Plans.md" }

        window.beginRename("Trip Plans.md")
        await window.endRename("Trip Plans.md", to: "Itinerary")
        #expect(window.openFile == "Itinerary.md")
        #expect(!app.services.workspaceState.isAutoNamed("Itinerary.md", in: .internal(.notes)))
        try await waitUntil { document.session?.url.lastPathComponent == "Itinerary.md" }
        let timer = window.autoNameTimer
        type("# Something Else\n", into: document)
        #expect(window.autoNameTimer == timer)
        await window.deactivate()
    }

    @Test(arguments: [("  Notes  ", "Notes.md"), ("", "Welcome.md"), ("Welcome.md", "Welcome.md")])
    func renameTrimsAndKeepsAnEmptyOrUnchangedName(typed: String, kept: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        window.beginRename("Welcome.md")
        await window.endRename("Welcome.md", to: typed)
        #expect(window.children(of: "").map(\.name) == [kept])
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aNoteRenamesWithoutItsExtension() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        let draft = try RenameDraft(node: #require(window.children(of: "").first))
        #expect(draft.stem == "Welcome")
        #expect(draft.name("Welcome") == "Welcome.md")
        #expect(draft.name("Notes.md") == "Notes.md")

        window.beginRename("Welcome.md")
        await window.endRename("Welcome.md", to: draft.name(" Notes "))
        #expect(window.children(of: "").map(\.name) == ["Notes.md"])
        await window.deactivate()
    }

    @Test
    func aRenameAnotherReplacedStillSaves() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        window.beginRename("Welcome.md")
        let session = window.renameSession
        await window.newFolder()
        let folder = try #require(window.renaming)
        await window.endRename("Welcome.md", to: "Notes", session: session)
        #expect(window.children(of: "").map(\.name).contains("Notes.md"))
        #expect(window.renaming == folder)
        await window.endRename(folder, to: "Trips", session: window.renameSession)
        #expect(window.renaming == nil)
        #expect(window.children(of: "").map(\.name).contains("Trips"))
        await window.deactivate()
    }

    @Test
    func askingToTrashARenamedItemEndsTheRename() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        window.beginRename("Welcome.md")
        window.confirmMoveToTrash("Welcome.md")
        await window.endRename("Welcome.md", to: "Notes", session: window.renameSession)
        await window.moveToTrash("Welcome.md")
        #expect(window.children(of: "").isEmpty)
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aLockQuestionPointsAtTheRowThatAskedIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: nil)
        let window = await app.window(.internal(.notes))
        window.rowsOnScreen["Welcome.md"] = 1

        await window.changeLock(of: "Welcome.md", fromRow: true)
        #expect(window.confirmation?.anchor == .row("Welcome.md"))
        window.cancelConfirmation()
        // The menu bar's command, whose note may have no row on screen.
        await window.changeLock(of: "Welcome.md")
        #expect(window.confirmation?.anchor == .window)
        await window.deactivate()
    }

    @Test
    func aLockQuestionPointsAtNoRowOnceAnotherNoteIsSelected() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        window.rowsOnScreen["Welcome.md"] = 1

        let asking = Task { await window.changeLock(of: "Welcome.md", fromRow: true) }
        _ = try await answerSheet(window) {
            try await app.services.notes.setPassword("one", hint: nil)
            window.selectedPath = "Other.md"
        }
        await asking.value
        #expect(window.confirmation?.anchor == .window)
        await window.deactivate()
    }

    @Test
    func renameProblemsBecomeAlerts() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        window.beginRename("Welcome.md")
        await window.endRename("Welcome.md", to: "a/b")
        #expect(window.error?.message == "Names can't contain “/” or “:”.")
        await window.deactivate()
    }

    @Test
    func trashingTheOpenFileClosesItFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let session = try #require(window.document?.session)

        await window.moveToTrash("Welcome.md")
        #expect(window.document == nil)
        #expect(window.openFile == nil)
        #expect(session.phase == .closed)
        #expect(window.children(of: "").isEmpty)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Welcome.md").path))
        await window.deactivate()
    }

    @Test
    func aFileOpenInAnotherWindowPointsThere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let first = await app.window(.internal(.notes))
        await first.open("Welcome.md")
        let second = await app.window(.folder(at: notes))

        await second.open("Welcome.md")
        guard case .elsewhere(let owner) = second.document?.content else {
            Issue.record("Expected the file to be open elsewhere")
            return
        }
        #expect(owner == first.owner)
        await first.deactivate()
        await second.deactivate()
    }

    @Test
    func revealInFinderGoesThroughTheSystem() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        window.revealInFinder("Welcome.md")
        #expect(app.system.revealed.first?.first?.lastPathComponent == "Welcome.md")
        await window.deactivate()
    }

    /// What a keystroke in the source editor does, without a text view: the text changes, and the editor says so.
    private func type(_ text: String, into document: OpenDocument) {
        document.editor.load(text)
        document.editor.onTextChange?()
    }
}
