import AppKit
import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Drops onto the sidebar from AppKit's drags rather than the list's own (`SidebarDragController+NativeDrags.swift`):
/// files from Finder, and items from another window's sidebar. Driven as the list's drop view drives them, over rows
/// framed as the list lays them out.
extension WorkspaceWindowModelTests {
    /// Every operation Finder's own drags offer, with no key held.
    static let finderMask: NSDragOperation = [.copy, .link, .generic, .move, .delete]

    /// A note from Finder dropped on a folder moves in, copies of the images it shows beside it, its links to other
    /// files as written; a resting pointer opens the folder on the way; and one undo takes it back out.
    @Test
    func aNoteFromFinderMovesInWithCopiesOfItsImagesAndUndoes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let trip = try outside.write("![p](p.png)\n[o](Other.md)\n", to: "Trip.md")
        _ = try outside.write("png", to: "p.png")
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let drag = Self.drag(window)
        let payload = SidebarDropPayload(files: [trip])

        #expect(Self.nativeDrag(drag, payload, over: "Archive", allowing: Self.finderMask) == .move)
        #expect(drag.candidate?.target == "Archive")
        #expect(drag.candidate?.opensAfterPause == true)
        try await waitUntil { window.isExpanded("Archive") }
        await asOneEvent(manager) {
            #expect(Self.nativeDrop(drag, payload, over: "Archive", allowing: Self.finderMask))
            await drag.dropping?.value
        }

        #expect(drag.nativeDrag == nil && drag.candidate == nil)
        #expect(manager.undoActionName == "Move")
        #expect(window.children(of: "Archive").contains { $0.name == "Trip.md" })
        #expect(!FileManager.default.fileExists(atPath: trip.path))
        #expect(FileManager.default.fileExists(atPath: outside.url.appendingPathComponent("p.png").path), "A copy, not the image")
        let landed = notes.appendingPathComponent("Archive/Trip.md")
        let text = try contents(of: landed)
        #expect(text.hasSuffix("[o](Other.md)\n"))
        let image = try #require(text.split(separator: "(").dropFirst().first?.split(separator: ")").first.map(String.init))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive").appendingPathComponent(image).path))

        await settle(window) { manager.undo() }
        #expect(try contents(of: trip) == "![p](p.png)\n[o](Other.md)\n")
        #expect(!FileManager.default.fileExists(atPath: landed.path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive").appendingPathComponent(image).path))
        #expect(!window.children(of: "Archive").contains { $0.name == "Trip.md" })

        await settle(window) { manager.redo() }
        #expect(FileManager.default.fileExists(atPath: landed.path))
        #expect(!FileManager.default.fileExists(atPath: trip.path))
        await window.deactivate()
    }

    /// With Option held, Finder's drags offer only a copy: the file stays where it was, and undoing sends the copy to
    /// the Trash. Several files dropped together undo as one.
    @Test
    func anOptionDropFromFinderCopiesAndSeveralFilesUndoAsOne() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let one = try outside.write("# One\n", to: "One.md")
        let two = try outside.write("# Two\n", to: "Two.md")
        let notes = try Self.notes(in: app, files: [:])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let drag = Self.drag(window)
        let payload = SidebarDropPayload(files: [one, two])

        #expect(Self.nativeDrag(drag, payload, over: nil, allowing: .copy) == .copy)
        #expect(drag.candidate?.target == "")
        await asOneEvent(manager) {
            #expect(Self.nativeDrop(drag, payload, over: nil, allowing: .copy))
            await drag.dropping?.value
        }

        #expect(manager.undoActionName == "Copy")
        #expect(try contents(of: notes.appendingPathComponent("One.md")) == "# One\n")
        #expect(try contents(of: notes.appendingPathComponent("Two.md")) == "# Two\n")
        #expect(FileManager.default.fileExists(atPath: one.path) && FileManager.default.fileExists(atPath: two.path))

        await settle(window) { manager.undo() }
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("One.md").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Two.md").path))
        #expect(!manager.canUndo)
        await settle(window) { manager.redo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("One.md").path))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Two.md").path))
        await window.deactivate()
    }

    /// Two notes dropped together, one image beside them both, undo, redo, and undo again each the other way round from
    /// the last: the image's copy goes with the second undo too, and their names come back as they first were.
    @Test
    func severalDroppedNotesGoTheSameWayEachTime() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let trip = try outside.write("![p](p.png)\n", to: "Trip.md")
        let day = try outside.write("![p](p.png) day\n", to: "Day.md")
        _ = try outside.write("png", to: "p.png")
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let archive = notes.appendingPathComponent("Archive")
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let drag = Self.drag(window)
        await asOneEvent(manager) {
            #expect(Self.nativeDrop(drag, SidebarDropPayload(files: [trip, day]), over: "Archive", allowing: Self.finderMask))
            await drag.dropping?.value
        }
        let landed = try Set(FileManager.default.contentsOfDirectory(atPath: archive.path))

        await settle(window) { manager.undo() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path) == ["Log.md"])
        await settle(window) { manager.redo() }
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: archive.path)) == landed)
        #expect(window.error == nil)
        await settle(window) { manager.undo() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path) == ["Log.md"], "Nothing left behind")
        #expect(try contents(of: trip) == "![p](p.png)\n")
        #expect(try contents(of: day) == "![p](p.png) day\n")
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// Cancel partway through redoing a drop's copies keeps the ones that went, which undo takes back.
    @Test
    func aRedoCancelledPartwayKeepsWhatWentUndoable() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let one = try outside.write("# One\n", to: "One.md")
        let two = try outside.write("# Two\n", to: "Two.md")
        let notes = try Self.notes(in: app, files: [:])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let drag = Self.drag(window)
        await asOneEvent(manager) {
            #expect(Self.nativeDrop(drag, SidebarDropPayload(files: [one, two]), over: nil, allowing: .copy))
            await drag.dropping?.value
        }
        await settle(window) { manager.undo() }
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("One.md").path))

        let hold = HeldReads(of: two)
        defer { hold.stop() }
        let sleepers = app.clock.pendingSleepers + 1
        manager.redo()
        try await waitUntil { hold.state.holding == 1 }
        await app.clock.waitForSleepers(sleepers)
        app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        try await waitUntil { window.folderTransfer?.isCancellable == true }
        window.cancelFolderTransfer()
        hold.letGo()
        await window.lastFileUndo?.value

        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("One.md").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Two.md").path))
        #expect(manager.canUndo)
        await settle(window) { manager.undo() }
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("One.md").path))
        await window.deactivate()
    }

    /// A note dropped with the folder of images it shows goes after it, finding them where they land, rather than copying
    /// them beside itself and setting the folder apart; a file dropped with the folder it's in goes with the folder.
    @Test
    func aNoteDroppedWithItsImagesFindsThemWhereTheyLand() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let agenda = try outside.write("![p](assets/p.png)\n", to: "Agenda.md")
        _ = try outside.write("png", to: "assets/p.png")
        _ = try outside.write("# Day\n", to: "Trip/Day.md")
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let archive = notes.appendingPathComponent("Archive")
        let window = await app.window(.internal(.notes))
        let drag = Self.drag(window)
        let files = [agenda, outside.url.appendingPathComponent("assets"), outside.url.appendingPathComponent("Trip"),
                     outside.url.appendingPathComponent("Trip/Day.md")]

        #expect(Self.nativeDrop(drag, SidebarDropPayload(files: files), over: "Archive", allowing: Self.finderMask))
        await drag.dropping?.value

        #expect(window.error == nil)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: archive.path)) == ["Agenda.md", "assets", "Log.md", "Trip"])
        #expect(try contents(of: archive.appendingPathComponent("Agenda.md")) == "![p](assets/p.png)\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.appendingPathComponent("assets").path) == ["p.png"])
        #expect(try contents(of: archive.appendingPathComponent("Trip/Day.md")) == "# Day\n")
        await window.deactivate()
    }

    /// Dropped with the folders of images they show, into a folder that already has folders by those names, notes still
    /// show their own images, however the folders were set apart, and again after undo and redo.
    @Test
    func droppedNotesShowTheirOwnImagesWhereverTheirFoldersLand() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let trip = try outside.write("![p](assets/p.png)\n", to: "Trip.md")
        _ = try outside.write("trip", to: "assets/p.png")
        _ = try outside.write("![q](../images/q.png)\n", to: "Notes/Day.md")
        _ = try outside.write("day", to: "images/q.png")
        let notes = try Self.notes(in: app, files: ["Archive/assets/p.png": "other", "Archive/images/q.png": "other"])
        let archive = notes.appendingPathComponent("Archive")
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let drag = Self.drag(window)
        let files = [trip, outside.url.appendingPathComponent("assets"), outside.url.appendingPathComponent("Notes"),
                     outside.url.appendingPathComponent("images")]
        await asOneEvent(manager) {
            #expect(Self.nativeDrop(drag, SidebarDropPayload(files: files), over: "Archive", allowing: Self.finderMask))
            await drag.dropping?.value
        }

        for round in ["dropped", "redone"] {
            #expect(try Self.shownImage(in: archive.appendingPathComponent("Trip.md")) == "trip", "\(round)")
            #expect(try Self.shownImage(in: archive.appendingPathComponent("Notes/Day.md")) == "day", "\(round)")
            #expect(try contents(of: archive.appendingPathComponent("assets/p.png")) == "other")
            #expect(window.error == nil)
            await settle(window) { manager.undo() }
            #expect(try Self.shownImage(in: trip) == "trip")
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: archive.path)) == ["assets", "images"])
            if round == "dropped" {
                await settle(window) { manager.redo() }
            }
        }
        await window.deactivate()
    }

    /// What the first link in the note at `url` leads to, read as text.
    private static func shownImage(in url: URL) throws -> String {
        let text = try contents(of: url)
        let link = try #require(text.split(separator: "(").dropFirst().first?.split(separator: ")").first.map(String.init))
        return try contents(of: url.deletingLastPathComponent().appendingPathComponent(try #require(link.removingPercentEncoding)))
    }

    /// A sidebar item that holds the workspace's folder, or another open window's, isn't taken: it would carry that
    /// workspace along.
    @Test
    func aDraggedItemHoldingAWorkspaceIsRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folders = try TemporaryFolder()
        defer { folders.cleanUp() }
        _ = try folders.write("# Note\n", to: "Outer/Inner/Note.md")
        let outer = await app.window(.folder(at: folders.url.appendingPathComponent("Outer")))
        let inner = await app.window(.folder(at: folders.url.appendingPathComponent("Outer/Inner")))
        let notes = await app.window(.internal(.notes))
        let dragged = SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: outer.workspace, path: "Inner")

        #expect(inner.droppedItems(SidebarDropPayload(item: dragged)) == nil, "Its own folder")
        #expect(notes.droppedItems(SidebarDropPayload(item: dragged)) == nil, "Another window's folder")
        let note = SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: outer.workspace, path: "Inner/Note.md")
        #expect(notes.droppedItems(SidebarDropPayload(item: note)) == [.there(outer, "Inner/Note.md")])
        #expect(inner.droppedItems(SidebarDropPayload(item: note)) == [.here("Note.md")], "Its own, held by the other")
        await notes.deactivate()
        await inner.deactivate()
        await outer.deactivate()
    }

    /// Finder's rules: a move on one volume and a copy onto another, Option forcing a copy and Command a move; nothing
    /// for a link.
    @Test
    func dropsMoveOnOneVolumeAndCopyOntoAnother() {
        #expect(sidebarDropOperation(allowed: Self.finderMask, sameVolume: true) == .move)
        #expect(sidebarDropOperation(allowed: Self.finderMask, sameVolume: false) == .copy)
        #expect(sidebarDropOperation(allowed: .copy, sameVolume: true) == .copy)
        #expect(sidebarDropOperation(allowed: .generic, sameVolume: false) == .generic)
        #expect(sidebarDropOperation(allowed: .move, sameVolume: false) == .move)
        #expect(sidebarDropOperation(allowed: .link, sameVolume: true) == [])
        #expect(sidebarDropOperation(allowed: [.copy, .generic], sameVolume: true) == .copy, "Offering no move")
        #expect(sidebarDropOperation(allowed: [.generic, .link], sameVolume: false) == .generic)
    }

    /// The workspace's own note, dragged from Finder or back into the list it left, moves as the list's own drag
    /// would: never into the folder it's in, and links to it follow.
    @Test
    func theWorkspacesOwnNoteDroppedBackMovesWithinItAndLinksFollow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip.md": "# Trip\n", "Index.md": "[t](Trip.md)\n", "Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        let drag = Self.drag(window)
        let fromFinder = SidebarDropPayload(files: [notes.appendingPathComponent("Trip.md")])
        let dragged = SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: .internal(.notes), path: "Trip.md")

        #expect(window.droppedItems(fromFinder) == [.here("Trip.md")])
        #expect(window.droppedItems(SidebarDropPayload(item: dragged)) == [.here("Trip.md")])
        // Inside a folder linked in, it's still this workspace's, which its file's URL can't tell.
        let linked = try TemporaryFolder()
        defer { linked.cleanUp() }
        let inLink = try linked.write("# x\n", to: "x.md")
        try FileManager.default.createSymbolicLink(at: notes.appendingPathComponent("Linked"), withDestinationURL: linked.url)
        let linkedItem = SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: .internal(.notes), path: "Linked/x.md")
        #expect(window.droppedItems(SidebarDropPayload(item: linkedItem, files: [inLink])) == [.here("Linked/x.md")])
        #expect(Self.nativeDrag(drag, fromFinder, over: "Index.md", allowing: Self.finderMask) == [])
        #expect(drag.candidate == nil, "Not into the folder it's in")
        drag.nativeDragEnded()
        // With a file from outside, the folder it's in takes the drop: the other file still has somewhere to go.
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let mixed = SidebarDropPayload(files: [notes.appendingPathComponent("Trip.md"), try outside.write("# Idea\n", to: "Idea.md")])
        #expect(Self.nativeDrag(drag, mixed, over: "Index.md", allowing: Self.finderMask, sequence: 2) == .move)
        #expect(drag.candidate?.target == "")
        drag.nativeDragEnded()
        #expect(Self.nativeDrop(drag, SidebarDropPayload(item: dragged), over: "Archive", allowing: Self.finderMask))
        await drag.dropping?.value

        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Trip.md").path))
        #expect(try contents(of: notes.appendingPathComponent("Index.md")) == "[t](Archive/Trip.md)\n")
        await window.deactivate()
    }

    /// An item dragged from another window's sidebar goes through that window, onto its undo, which takes it back, its
    /// list asked to take the keyboard; one from another run of the app goes by its file, through the window holding it
    /// all the same.
    @Test
    func anItemFromAnotherWindowMovesThroughThatWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip.md": "# Trip\n"])
        let journal = try app.services.workspaces.create(named: "Journal")
        let journalFolder = try #require(app.services.workspaces.directory(for: journal.id))
        try FileManager.default.createDirectory(at: journalFolder.appendingPathComponent("Days"), withIntermediateDirectories: true)
        let source = await app.window(.internal(.notes))
        let sourceUndo = undoable(source)
        let window = await app.window(.internal(journal.id))
        let windowUndo = undoable(window)
        await window.loadTree()
        let drag = Self.drag(window)
        let url = notes.appendingPathComponent("Trip.md")
        let item = SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: .internal(.notes), path: "Trip.md")
        let elsewhere = SidebarDraggedItem(launch: UUID(), workspace: .internal(.notes), path: "Trip.md")

        #expect(window.droppedItems(SidebarDropPayload(item: item, files: [url])) == [.there(source, "Trip.md")])
        #expect(window.droppedItems(SidebarDropPayload(item: elsewhere, files: [url])) == [.there(source, "Trip.md")])
        let elsewhereHere = SidebarDraggedItem(launch: UUID(), workspace: .internal(journal.id), path: "Days")
        #expect(window.droppedItems(SidebarDropPayload(item: elsewhereHere, files: [url])) == [.there(source, "Trip.md")])
        // The other workspace's own folder would take that workspace along.
        #expect(window.droppedItems(SidebarDropPayload(files: [notes])) == nil)
        await asOneEvent(sourceUndo) {
            #expect(Self.nativeDrop(drag, SidebarDropPayload(item: item, files: [url]), over: "Days", allowing: Self.finderMask))
            await drag.dropping?.value
        }

        #expect(try contents(of: journalFolder.appendingPathComponent("Days/Trip.md")) == "# Trip\n")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(sourceUndo.undoActionName == "Move")
        #expect(!windowUndo.canUndo)
        #expect(source.wantsListFocus == .always, "Its list asks for the keyboard, whatever has it")
        await settle(source) { sourceUndo.undo() }
        #expect(try contents(of: url) == "# Trip\n")
        #expect(!FileManager.default.fileExists(atPath: journalFolder.appendingPathComponent("Days/Trip.md").path))
        // Dropped on a closed folder without a pause, it shows there all the same.
        window.setExpanded(false, folder: "Days")
        await asOneEvent(sourceUndo) { await window.drop([.there(source, "Trip.md")], into: "Days", copying: false) }
        #expect(window.isExpanded("Days"))
        await window.deactivate()
        await source.deactivate()
    }

    /// Nothing takes a drop of the workspace's own folder or one holding it, nor one while the list is searching or filtered.
    @Test
    func dropsThatCantGoShowNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        let drag = Self.drag(window)
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let note = try outside.write("# Note\n", to: "Note.md")

        for folder in [notes, notes.deletingLastPathComponent(), URL(fileURLWithPath: "/")] {
            #expect(window.droppedItems(SidebarDropPayload(files: [note, folder])) == nil)
            #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [folder]), over: "Archive", allowing: Self.finderMask) == [])
            #expect(drag.candidate == nil)
            drag.nativeDragEnded()
        }
        window.searchQuery = "Log"
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: Self.finderMask) == [])
        #expect(drag.candidate == nil)
        window.searchQuery = ""
        window.setFiltering(true, by: "travel")
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: Self.finderMask) == [])
        drag.sourceChanged("Welcome.md")
        #expect(drag.isIdle, "Nor a drag out of a list of notes")
        #expect(!drag.isSourceEnabled("Welcome.md"), "Whose gesture would take a click that drifts")
        window.clearTagFilters()
        window.beginRename("Welcome.md")
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: Self.finderMask) == [])
        #expect(drag.candidate == nil, "Not while a row is being renamed")
        window.renaming = nil
        // Control leaves only a link: no target shows until it's let go, where the pointer rests.
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: Self.finderMask, sequence: 2) == .move)
        #expect(drag.candidate?.target == "Archive")
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: .link, sequence: 2) == [])
        #expect(drag.candidate == nil)
        drag.geometryChanged(Self.geometry(window))
        #expect(drag.candidate == nil, "Nor as the list lays out again")
        #expect(Self.nativeDrag(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: Self.finderMask, sequence: 2) == .move)
        #expect(drag.candidate?.target == "Archive")
        #expect(!Self.nativeDrop(drag, SidebarDropPayload(files: [note]), over: "Archive", allowing: .link, sequence: 2))
        await drag.dropping?.value
        #expect(FileManager.default.fileExists(atPath: note.path))
        await window.deactivate()
    }

    // MARK: - Helpers

    /// A native drag of `payload` over the middle of `path`'s row, or below the rows for `nil`; what it would do.
    @discardableResult
    static func nativeDrag(
        _ drag: SidebarDragController,
        _ payload: SidebarDropPayload,
        over path: String?,
        allowing allowed: NSDragOperation,
        sequence: Int = 1
    ) -> NSDragOperation {
        drag.nativeDragMoved(native(drag, payload, over: path, allowing: allowed, sequence: sequence))
    }

    /// Drops it there; whether it went.
    static func nativeDrop(
        _ drag: SidebarDragController,
        _ payload: SidebarDropPayload,
        over path: String?,
        allowing allowed: NSDragOperation,
        sequence: Int = 1
    ) -> Bool {
        drag.nativeDragDropped(native(drag, payload, over: path, allowing: allowed, sequence: sequence))
    }

    private static func native(
        _ drag: SidebarDragController,
        _ payload: SidebarDropPayload,
        over path: String?,
        allowing allowed: NSDragOperation,
        sequence: Int
    ) -> SidebarNativeDrag {
        let geometry = geometry(drag.model)
        drag.geometryChanged(geometry)
        let frame = path.flatMap { geometry.rows[$0] }
        let location = frame.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 100, y: 1_000)
        return SidebarNativeDrag(sequence: sequence, payload: { payload }, location: location, allowed: allowed)
    }
}
