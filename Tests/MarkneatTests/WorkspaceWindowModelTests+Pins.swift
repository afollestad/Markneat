import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Pinned notes, which the sidebar lists above the folders instead of in them.
extension WorkspaceWindowModelTests {
    @Test
    func aPinnedNoteLeavesItsFolderForThePinnedSectionByName() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n", "Recipes/Miso.md": "m\n", "Archive/Kyoto.md": "a\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        for folder in ["Trips", "Recipes", "Archive"] {
            await window.load(folder)
        }

        window.setPinned(true, "Recipes/Miso.md")
        window.setPinned(true, "Trips/Kyoto.md")
        window.setPinned(true, "Archive/Kyoto.md")
        window.setPinned(true, "Trips")
        #expect(window.pinnedFiles().map(\.relativePath) == ["Archive/Kyoto.md", "Trips/Kyoto.md", "Recipes/Miso.md"])
        #expect(window.children(of: "Recipes").isEmpty)
        #expect(!window.isPinned("Trips"))

        window.setPinned(false, "Recipes/Miso.md")
        #expect(window.children(of: "Recipes").map(\.name) == ["Miso.md"])
        await window.deactivate()

        let reopened = await app.window(.internal(.notes))
        try await waitUntil { reopened.pinnedFiles().count == 2 }
        #expect(!reopened.isExpanded("Trips"))
        await reopened.deactivate()
    }

    /// Another device pinned a note in a folder this sidebar hasn't listed yet: it shows once the listing does.
    @Test
    func aPinArrivingBeforeItsFolderIsListedShowsOnceItIs() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: [:])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        try FileManager.default.createDirectory(at: notes.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        try Data("p\n".utf8).write(to: notes.appendingPathComponent("Projects/Plan.md"))

        app.services.workspaceState.setPins(["Projects/Plan.md"], in: .internal(.notes))
        window.refreshPinnedPaths()
        await window.load("")

        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Projects/Plan.md"] }
        #expect(!window.isExpanded("Projects"))
        await window.deactivate()
    }

    @Test
    func aPinComesBackWithItsTrashedNoteUndoneAndItsFolderStaysClosed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n"])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.loadTree()
        await window.load("Trips")
        window.setPinned(true, "Trips/Kyoto.md")

        await asOneEvent(manager) { await window.moveToTrash("Trips/Kyoto.md") }
        #expect(window.pinnedFiles().isEmpty)
        #expect(!window.isPinned("Trips/Kyoto.md"))

        await settle(window) { manager.undo() }
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Trips/Kyoto.md"] }
        #expect(!window.isExpanded("Trips"))
        await window.deactivate()
    }

    /// The folder's listing lands before the session follows the file, as it can for another app's rename.
    @Test
    func anOpenPinnedNoteRenamedByAnotherAppStaysPinned() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try Self.notes(in: app, files: ["Plan.md": "p\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        await window.open("Plan.md")
        window.setPinned(true, "Plan.md")

        try FileManager.default.moveItem(at: root.appending(path: "Plan.md"), to: root.appending(path: "Agenda.md"))
        await window.load("")
        window.openFileMoved(to: root.appending(path: "Agenda.md"))
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Agenda.md"] }
        #expect(window.children(of: "").map(\.relativePath) == ["Welcome.md"])
        await window.deactivate()
    }

    /// The session follows the file before the folders' listings land, as it does for a coordinated move.
    @Test(arguments: [
        ([("Travel/Trips", "Travel/Journeys")], "Travel/Journeys/Kyoto.md"),
        ([("Travel/Trips/Kyoto.md", "Archive/Kyoto.md")], "Archive/Kyoto.md"),
        ([("Travel/Trips", "Travel/Journeys"), ("Travel/Journeys/Kyoto.md", "Travel/Journeys/Tokyo.md")], "Travel/Journeys/Tokyo.md"),
        ([("Travel/Trips", "Archive/Trips")], "Archive/Trips/Kyoto.md")
    ])
    func anOpenPinnedNoteStaysPinnedAsAnotherAppMovesIt(moves: [(String, String)], to newPath: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try Self.notes(in: app, files: ["Travel/Trips/Kyoto.md": "k\n", "Travel/Trips/Nara.md": "n\n", "Archive/Old.md": "o\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        window.setExpanded(true, folder: "Travel")
        window.setExpanded(true, folder: "Travel/Trips")
        await window.open("Travel/Trips/Kyoto.md")
        window.setPinned(true, "Travel/Trips/Kyoto.md")
        try await waitUntil { window.pinnedFiles().count == 1 && window.children(of: "Travel/Trips").count == 1 }

        for (source, destination) in moves {
            try FileManager.default.moveItem(at: root.appending(path: source), to: root.appending(path: destination))
        }
        window.openFileMoved(to: root.appending(path: newPath))
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == [newPath] }
        let folders = ["", "Travel", "Travel/Trips", "Travel/Journeys", "Archive", "Archive/Trips"]
        let shown = folders.flatMap { window.children(of: $0).map(\.relativePath) }
        #expect(!shown.contains { $0.hasSuffix("Kyoto.md") || $0.hasSuffix("Tokyo.md") })
        await window.deactivate()
    }

    /// As Quick Open and a followed link reveal one.
    @Test
    func revealingAPinnedNoteOpensNoFolder() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        await window.load("Trips")
        window.setPinned(true, "Trips/Kyoto.md")

        await window.reveal("Trips/Kyoto.md").value
        #expect(window.openFile == "Trips/Kyoto.md")
        #expect(!window.isExpanded("Trips"))
        await window.deactivate()
    }

    @Test
    func pinNoteActsOnTheSelectedNoteOrElseTheOpenOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n", "Plan.md": "p\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        await window.open("Plan.md")
        window.selectedPath = nil
        #expect(window.pinCommandPath == "Plan.md")
        window.selectedPath = "Trips"
        #expect(window.pinCommandPath == nil)
        window.selectedPath = "Welcome.md"
        #expect(window.pinTitle(for: window.pinCommandPath) == "Pin Note")
        window.setPinned(true, "Welcome.md")
        #expect(window.pinTitle(for: window.pinCommandPath) == "Unpin Note")
        await window.deactivate()
    }

    @Test
    func aPinnedRowTakesNoDrop() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        await window.load("Trips")
        window.setPinned(true, "Trips/Kyoto.md")
        let drag = Self.drag(window)
        let open = Self.geometry(window)
        let pinned = open.rows["Trips/Kyoto.md"] ?? .zero
        let trips = open.rows["Trips"] ?? .zero

        Self.start(drag, "Welcome.md")
        Self.point(drag, at: "Trips/Kyoto.md")
        #expect(drag.candidate == nil)
        // Just above Trips, where the Notes header is, with the Pinned section open, then collapsed.
        drag.monitorMoved(to: CGPoint(x: trips.midX, y: trips.minY - 1))
        #expect(drag.candidate == nil)
        drag.geometryChanged(SidebarDragGeometry(rows: open.rows.filter { $0.key != "Trips/Kyoto.md" }, list: open.list, visible: open.visible))
        drag.monitorMoved(to: CGPoint(x: trips.midX, y: trips.minY - 1))
        #expect(drag.candidate == nil)
        Self.point(drag, at: "Trips")
        #expect(drag.candidate?.target == "Trips")
        drag.escape()
        drag.sourceEnded("Welcome.md")

        // Below the pinned note with the Notes section collapsed, where the top level would otherwise be.
        Self.start(drag, "Trips/Kyoto.md")
        drag.geometryChanged(SidebarDragGeometry(rows: open.rows.filter { $0.key == "Trips/Kyoto.md" }, list: open.list, visible: open.visible))
        drag.monitorMoved(to: CGPoint(x: pinned.midX, y: pinned.maxY + 4))
        #expect(drag.candidate == nil)
        drag.escape()
        drag.sourceEnded("Trips/Kyoto.md")
        await window.deactivate()
    }

    @Test
    func aPinnedNoteNeverShowsOutsideThePinnedSectionAsItOrItsFolderMoves() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trips/Kyoto.md": "k\n", "Archive/Old.md": "o\n", "Plan.md": "p\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        window.setExpanded(true, folder: "Archive")
        await window.load("Archive")
        window.setPinned(true, "Plan.md")
        // Each state the sidebar could draw, as the main actor is free at each of the work's suspensions.
        var shown: Set<[String]> = []
        let sampling = Task { @MainActor in
            while !Task.isCancelled {
                shown.insert(window.pinnedFiles().map(\.relativePath) + window.children(of: "").map(\.relativePath))
                await Task.yield()
            }
        }

        window.beginRename("Plan.md")
        await window.endRename("Plan.md", to: "Agenda")
        let drag = Self.drag(window)
        Self.start(drag, "Agenda.md")
        Self.point(drag, at: "Trips")
        drag.sourceEnded("Agenda.md")
        await drag.dropping?.value
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Trips/Agenda.md"] }
        #expect(!window.isExpanded("Trips"))
        window.beginRename("Trips")
        await window.endRename("Trips", to: "Travel")
        Self.start(drag, "Travel")
        Self.point(drag, at: "Archive")
        drag.sourceEnded("Travel")
        await drag.dropping?.value
        try await waitUntil { window.pinnedFiles().map(\.relativePath) == ["Archive/Travel/Agenda.md"] }
        sampling.cancel()
        await sampling.value

        let expected: Set<[String]> = [
            ["Plan.md", "Archive", "Trips", "Welcome.md"], ["Agenda.md", "Archive", "Trips", "Welcome.md"],
            ["Trips/Agenda.md", "Archive", "Trips", "Welcome.md"], ["Travel/Agenda.md", "Archive", "Travel", "Welcome.md"],
            ["Archive/Travel/Agenda.md", "Archive", "Welcome.md"]
        ]
        #expect(shown == expected)
        await window.deactivate()
    }
}
