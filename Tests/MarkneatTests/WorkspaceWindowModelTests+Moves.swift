import CoreGraphics
import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Moving and copying sidebar items by dragging them and through Move To and Copy To, and copying folders in and out
/// of iCloud workspaces, through the window's model. Drags are driven as the row's gesture and the event monitor drive
/// them, over rows framed as the list lays them out.
extension WorkspaceWindowModelTests {
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

    /// Dropped on a folder, a file moves into it with the images it shows, and the open file follows it there.
    @Test
    func aDropMovesTheFileIntoTheFolderWithItsImages() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip.md": "![p](assets/p.png)\n", "Archive/Log.md": "# Log\n"])
        try Self.png.write(to: Self.file("assets/p.png", in: notes))
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let drag = Self.drag(window)

        Self.start(drag, "Trip.md")
        Self.point(drag, at: "Archive")
        #expect(drag.candidate?.target == "Archive")
        #expect(drag.isDragged("Trip.md"))
        drag.sourceEnded("Trip.md")
        #expect(drag.isIdle)

        await drag.dropping?.value
        #expect(window.openFile == "Archive/Trip.md")
        #expect(try contents(of: notes.appendingPathComponent("Archive/Trip.md")) == "![p](assets/p.png)\n")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/assets/p.png").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trip.md").path))
        #expect(window.isExpanded("Archive"))
        await window.deactivate()
    }

    /// With Option down as the mouse comes up, the drop copies; past the last row, it goes to the top level.
    @Test
    func anOptionDropCopiesAndBelowTheRowsIsTheTopLevel() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        window.setExpanded(true, folder: "Archive")
        await window.loadTree()
        let drag = Self.drag(window)

        Self.start(drag, "Archive/Log.md")
        drag.monitorMoved(to: CGPoint(x: 100, y: 1_000))
        #expect(drag.candidate?.target == "")
        drag.monitorMouseUp(at: CGPoint(x: 100, y: 1_000), copying: true)
        try await waitUntil { drag.isIdle }
        await drag.dropping?.value

        #expect(window.children(of: "").contains { $0.name == "Log.md" })
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Log.md").path))
        await window.deactivate()
    }

    /// Nothing goes into the dragged folder, a folder inside it, or the folder it's already in; Escape holds the drag
    /// until the mouse comes up, which then drops nothing.
    @Test
    func dropsThatWouldDoNothingShowNothingAndEscapeCancels() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trip/Days/One.md": "1\n", "Trip/Plan.md": "x\n", "Other/Note.md": "y\n"])
        let window = await app.window(.internal(.notes))
        for folder in ["Trip", "Trip/Days"] {
            window.setExpanded(true, folder: folder)
        }
        await window.loadTree()
        let drag = Self.drag(window)

        Self.start(drag, "Trip")
        for path in ["Trip", "Trip/Days", "Trip/Plan.md", "Welcome.md"] {
            Self.point(drag, at: path)
            #expect(drag.candidate == nil, "Dropping Trip at \(path)")
        }
        Self.point(drag, at: "Other")
        #expect(drag.candidate?.target == "Other")
        drag.escape()
        #expect(drag.candidate == nil)
        #expect(!drag.isIdle)
        drag.sourceEnded("Trip")
        #expect(drag.isIdle)
        #expect(window.children(of: "").map(\.name).contains("Trip"))
        await window.deactivate()
    }

    /// A closed folder the pointer rests on opens; a click selects a row, but not during a drag, and nothing drags
    /// while a row is being renamed.
    @Test
    func aRestingPointerOpensAFolderAndClicksSelect() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let drag = Self.drag(window)

        drag.click("Archive")
        #expect(window.selectedPath == "Archive")
        // A press that wanders a few points, showing no target, is still a click.
        Self.start(drag, "Welcome.md")
        drag.sourceEnded("Welcome.md", travel: CGSize(width: 5, height: 3))
        #expect(drag.isIdle)
        #expect(window.selectedPath == "Welcome.md")
        drag.click("Archive")
        // One that went off over a folder and came back near where it started is a cancelled drag.
        Self.start(drag, "Welcome.md")
        Self.point(drag, at: "Welcome.md")
        Self.point(drag, at: "Archive")
        Self.point(drag, at: "Welcome.md")
        drag.sourceEnded("Welcome.md", travel: CGSize(width: 2, height: 1))
        #expect(window.selectedPath == "Archive")
        Self.start(drag, "Welcome.md")
        Self.point(drag, at: "Archive")
        #expect(drag.candidate?.opensAfterPause == true)
        try await waitUntil { window.isExpanded("Archive") }
        drag.click("Welcome.md")
        #expect(window.selectedPath == "Archive")
        drag.escape()
        drag.sourceEnded("Welcome.md")

        window.beginRename("Archive")
        drag.geometryChanged(Self.geometry(window))
        drag.sourceChanged("Welcome.md")
        #expect(drag.isIdle)
        await window.deactivate()
    }

    @Test
    func aControlClickSelectsNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let selected = window.selectedPath
        let drag = Self.drag(window, control: true)

        drag.click("Archive")
        #expect(window.selectedPath == selected)
        Self.start(drag, "Archive")
        drag.sourceEnded("Archive")
        #expect(drag.isIdle)
        #expect(window.selectedPath == selected)
        await window.deactivate()
    }

    /// A sidebar hidden mid-drag drops nothing where its border last showed.
    @Test
    func hidingTheSidebarMidDragDropsNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let drag = Self.drag(window)

        Self.start(drag, "Welcome.md")
        Self.point(drag, at: "Archive")
        #expect(drag.candidate?.target == "Archive")
        window.columnVisibility = .detailOnly
        drag.sourceEnded("Welcome.md")
        await drag.dropping?.value

        #expect(drag.isIdle)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Welcome.md").path))
        await window.deactivate()
    }

    /// A note that is a symbolic link is followed to where it moved, by its own name, not its target's, and reopens
    /// there when it was open.
    @Test
    func aMovedLinkIsFollowedByItsOwnName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Real.md": "# Real\n", "Archive/Log.md": "# Log\n"])
        try FileManager.default.createSymbolicLink(
            at: notes.appendingPathComponent("Link.md"), withDestinationURL: notes.appendingPathComponent("Real.md")
        )
        let window = await app.window(.internal(.notes))
        window.select("Link.md")

        await window.transfer("Link.md", into: "Archive", copying: false)

        #expect(window.selectedPath == "Archive/Link.md")
        #expect(window.isExpanded("Archive"))
        #expect(window.openFile == "Archive/Link.md")
        #expect(window.document?.session?.url.deletingLastPathComponent().lastPathComponent == "Archive")
        await window.deactivate()
    }

    /// Move To offers folders the sidebar never listed, inside folders never opened.
    @Test
    func moveToOffersFoldersNeverListed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trip/Days/Kyoto/One.md": "1\n", "Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        _ = await window.fileIndexSettled()

        #expect(window.folderDestinations(for: "Archive/Log.md", copying: false).map(\.title)
            == ["Top Level", "Trip", "Trip › Days", "Trip › Days › Kyoto"])
        await window.deactivate()
    }

    /// Move To lists the workspace's folders, never the item's own or anything inside it, and the other
    /// workspaces; a move there takes the open file out of this window.
    @Test
    func moveToListsFoldersAndSendsFilesToOtherWorkspaces() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip/Days/One.md": "1\n", "Archive/Log.md": "# Log\n"])
        let journal = try app.services.workspaces.create(named: "Journal")
        let window = await app.window(.internal(.notes))
        window.setExpanded(true, folder: "Trip")
        await window.loadTree()

        #expect(window.folderDestinations(for: "Trip/Days/One.md", copying: false).map(\.title) == ["Top Level", "Archive", "Trip"])
        #expect(window.folderDestinations(for: "Trip/Days/One.md", copying: true).map(\.title) == ["Top Level", "Archive", "Trip", "Trip › Days"])
        #expect(window.folderDestinations(for: "Trip", copying: false).map(\.title) == ["Archive"])
        #expect(window.workspaceDestinations.map(\.title) == ["Journal"])

        // A rename open on what moves ends without a word, and never renames the file at its old path.
        window.beginRename("Trip/Days/One.md")
        await window.transfer("Trip/Days", to: .folder("Archive"), copying: false)
        #expect(window.renaming == nil)
        await window.endRename("Trip/Days/One.md", to: "Renamed")
        #expect(window.error == nil)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Days/One.md").path))

        await window.open("Archive/Log.md")
        await window.transfer("Archive/Log.md", to: .workspace(.internal(journal.id)), copying: false)
        #expect(window.openFile == nil)
        let journalFolder = try #require(app.services.workspaces.directory(for: journal.id))
        #expect(try contents(of: journalFolder.appendingPathComponent("Log.md")) == "# Log\n")
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Log.md").path))
        await window.deactivate()
    }

    /// Import copies a folder into a new iCloud workspace named after it and opens it; Export copies this workspace
    /// out to a folder named after it.
    @Test
    func importAndExportCopyFoldersInAndOut() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        try outside.write("# Idea\n", to: "Vault/Ideas/Idea.md")
        try outside.write("{}", to: "Vault/.obsidian/app.json")
        let window = await app.window(.internal(.notes))

        app.system.folderToImport = outside.url.appendingPathComponent("Vault")
        await window.importFolder()
        try await waitUntil { app.services.workspaces.workspaces.contains { $0.name == "Vault" } }
        let vault = try #require(app.services.workspaces.workspaces.first { $0.name == "Vault" })
        let vaultFolder = try #require(app.services.workspaces.directory(for: vault.id))
        #expect(try contents(of: vaultFolder.appendingPathComponent("Ideas/Idea.md")) == "# Idea\n")
        #expect(!FileManager.default.fileExists(atPath: vaultFolder.appendingPathComponent(".obsidian").path))
        #expect(app.opened.workspaces.last == .internal(vault.id))

        app.system.exportFolder = outside.url
        await window.exportWorkspace()
        #expect(window.folderTransfer == nil)
        #expect(try contents(of: outside.url.appendingPathComponent("Notes/Welcome.md")) == WelcomeTemplate.markdown)
        await window.deactivate()
    }

    @Test
    func importAndExportNameAFileTheyCantRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let idea = try outside.write("# Idea\n", to: "Vault/Ideas/Idea.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: idea.path)
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))

        app.system.folderToImport = outside.url.appendingPathComponent("Vault")
        await window.importFolder()
        try await waitUntil { window.error != nil }
        #expect(window.error?.title == "Couldn't Import “Vault”")
        #expect(window.error?.message.contains("“Ideas/Idea.md”") == true)
        window.error = nil

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notes.appendingPathComponent("Archive/Log.md").path)
        app.system.exportFolder = outside.url
        await window.exportWorkspace()
        try await waitUntil { window.error != nil }
        #expect(window.error?.title == "Couldn't Export “Notes”")
        #expect(window.error?.message.contains("“Archive/Log.md”") == true)
        await window.deactivate()
    }

    /// A workspace whose name holds `/` exports under its folder's safe name rather than failing or nesting.
    @Test
    func exportUsesTheWorkspaceFoldersName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work/Life")
        let window = await app.window(.internal(work.id))

        app.system.exportFolder = outside.url
        await window.exportWorkspace()
        #expect(!window.showsErrors)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.url.path) == ["Work-Life"])
        await window.deactivate()
    }

    /// Export refuses while the open file's edits won't save, rather than copying the disk's version without a word;
    /// closing the window during an export removes what it copied.
    @Test
    func exportRefusesUnsavedEditsAndStopsCleanly() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        app.system.exportFolder = outside.url

        // The file can't be written, so its edit can't save.
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: notes.appendingPathComponent("Welcome.md").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.appendingPathComponent("Welcome.md").path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }
        document.editor.load("# Unsaved\n")
        document.editor.onTextChange?()
        await window.exportWorkspace()
        #expect(window.error?.title == "Couldn't Export “Notes”")
        #expect(window.folderTransfer == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.url.path).isEmpty)
        await window.discardUnsavedEdits(then: nil)
        window.error = nil
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)

        // Held mid-copy, reading this note, until the window has begun closing.
        try Data("# Held\n".utf8).write(to: notes.appendingPathComponent("Held.md"))
        let hold = HeldReads(of: notes.appendingPathComponent("Held.md"))
        defer { hold.stop() }
        let export = Task { await window.exportWorkspace() }
        try await waitUntil { hold.state.holding == 1 }
        #expect(window.folderTransfer != nil)
        let closing = Task { await window.deactivate() }
        // Not observable; set as closing begins, just before the copy is cancelled.
        while window.isActive {
            await Task.yield()
        }
        hold.letGo()
        await closing.value
        await export.value
        #expect(window.folderTransfer == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.url.path).isEmpty)
    }

    /// The open file's edits are saved before it moves; ones that really won't save keep it where it is.
    @Test
    func aMoveWaitsForTheOpenFileToSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        document.editor.load("# Saved first\n")
        document.editor.onTextChange?()
        await window.transfer("Welcome.md", into: "Archive", copying: true)
        #expect(window.error == nil)
        #expect(try contents(of: notes.appendingPathComponent("Archive/Welcome.md")) == "# Saved first\n")

        let welcome = notes.appendingPathComponent("Welcome.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: welcome.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: welcome.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }
        document.editor.load("# Won't save\n")
        document.editor.onTextChange?()
        await window.transfer("Welcome.md", into: "Archive", copying: false)
        #expect(window.error?.title == "Couldn't Save “Welcome.md”")
        #expect(FileManager.default.fileExists(atPath: welcome.path))
        await window.discardUnsavedEdits(then: nil)
        await window.deactivate()
    }

    /// Closing the window waits for a move under way to finish.
    @Test
    func closingWaitsForAMoveUnderWay() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        let finished = Flag()
        let clock = app.clock
        window.transferring = Task {
            try? await clock.sleep(for: .seconds(1))
            finished.isSet = true
        }
        await clock.waitForSleepers(1)
        let closing = Task { await window.deactivate() }
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(!finished.isSet)
        clock.advance(by: .seconds(1))
        await closing.value
        #expect(finished.isSet)
    }

    /// A copy's progress shows about once per percent, however many files report it.
    @Test
    func progressIsReportedAboutOncePerPercent() {
        let throttle = ProgressThrottle()
        let admitted = (1...10_000).map { Double($0) / 10_000 }.filter(throttle.admits)
        #expect(admitted.count <= 101)
        #expect(admitted.last == 1)
    }

    // MARK: - Helpers

    /// The Notes workspace's folder, with `files` written into it.
    static func notes(in app: TestApp, files: [String: String]) throws -> URL {
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        for (path, text) in files {
            try Data(text.utf8).write(to: file(path, in: notes))
        }
        return notes
    }

    /// `path` in `folder`, its folders made.
    static func file(_ path: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return url
    }

    static func drag(_ window: WorkspaceWindowModel, option: Bool = false, control: Bool = false) -> SidebarDragController {
        SidebarDragController(model: window, system: SidebarDragSystem(
            sleep: { _ in },
            isEscapePressed: { false },
            isPointerDown: { true },
            isOptionPressed: { option },
            isControlPressed: { control }
        ))
    }

    static func start(_ drag: SidebarDragController, _ path: String) {
        drag.geometryChanged(geometry(drag.model))
        drag.sourceChanged(path)
        #expect(!drag.isIdle, "The drag of \(path) started")
    }

    /// The middle of `path`'s row.
    static func point(_ drag: SidebarDragController, at path: String) {
        drag.geometryChanged(geometry(drag.model))
        let frame = geometry(drag.model).rows[path] ?? .zero
        drag.monitorMoved(to: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Every shown row, in the list's order, 28pt apart with 16pt frames.
    static func geometry(_ window: WorkspaceWindowModel) -> SidebarDragGeometry {
        let layout = SidebarDragLayout.make(pinned: window.pinnedFiles(), children: window.children(of:), isExpanded: window.isExpanded)
        var rows: [String: CGRect] = [:]
        for (index, row) in layout.rows.enumerated() {
            rows[row.path] = CGRect(x: 10, y: CGFloat(index) * 28 + 6, width: 240, height: 16)
        }
        let list = CGRect(x: 0, y: 0, width: 260, height: 2_000)
        return SidebarDragGeometry(rows: rows, list: list, visible: list)
    }
}

@MainActor
private final class Flag {
    var isSet = false
}
