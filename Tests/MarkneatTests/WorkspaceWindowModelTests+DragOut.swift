import AppKit
import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The list's own drag leaving the list, handed to AppKit (`SidebarDragController.handOff()`): what it carries, the rows
/// while AppKit runs it, and the list once it ends. AppKit's session itself can't run in a test.
extension WorkspaceWindowModelTests {
    /// Handed off, the drag carries the item's file and the item, which this window reads back as its own; no row
    /// clicks meanwhile, the dragged one stays faded, and the drag can come back over the list to drop.
    @Test
    func aDragLeavingTheListCarriesItsItemAndHoldsTheRows() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip.md": "# Trip\n", "Archive/Log.md": "# Log\n"])
        let window = await app.window(.internal(.notes))
        await window.loadTree()
        let drag = Self.drag(window)

        Self.start(drag, "Trip.md")
        Self.point(drag, at: "Archive")
        #expect(drag.candidate?.target == "Archive")
        let handOff = try #require(drag.handOff())
        #expect(drag.candidate == nil)
        #expect(drag.handOff() == nil, "Once")
        #expect(handOff.item == SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: .internal(.notes), path: "Trip.md"))
        #expect(handOff.url.canonicalFilePath == notes.appendingPathComponent("Trip.md").canonicalFilePath)
        #expect(drag.isDragged("Trip.md") && !drag.isSourceEnabled("Trip.md") && !drag.isSourceEnabled("Welcome.md"))
        drag.click("Welcome.md")
        #expect(window.selectedPath == nil, "No row clicks")

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([SidebarPasteboard.item(for: handOff)]))
        let payload = SidebarPasteboard.payload(on: pasteboard)
        #expect(payload.item == handOff.item)
        #expect(payload.files.map(\.canonicalFilePath) == [handOff.url.canonicalFilePath])
        #expect(Self.nativeDrag(drag, payload, over: "Archive", allowing: [.copy, .move, .generic]) == .move)
        #expect(drag.candidate?.target == "Archive", "Back over the list")
        drag.nativeDragEnded()

        drag.handOffEnded(handOff, operation: .copy)
        #expect(drag.isIdle && !drag.isDragged("Trip.md"))
        drag.click("Welcome.md")
        #expect(window.selectedPath == "Welcome.md")
        await window.deactivate()
    }

    /// A drag out that Finder moved, or that took the open note, leaves the list showing the item gone; the note's
    /// typing went with it. One whose item is still there (a sidebar's drop moves it afterwards) reads no listing.
    @Test
    func aDragOutMovedAwayLeavesTheListWithoutIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trip.md": "# Trip\n"])
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Trip\n\nTyped\n")
        document.editor.onTextChange?()
        let drag = Self.drag(window)

        Self.start(drag, "Trip.md")
        let kept = try #require(drag.handOff())
        await drag.dropping?.value
        #expect(try contents(of: kept.url) == "# Trip\n\nTyped\n")
        let saving = drag.dropping
        drag.handOffEnded(kept, operation: .move)
        #expect(drag.isIdle && drag.dropping == saving)

        Self.start(drag, "Trip.md")
        let handOff = try #require(drag.handOff())
        try FileManager.default.moveItem(at: handOff.url, to: outside.url.appendingPathComponent("Trip.md"))
        drag.handOffEnded(handOff, operation: .move)
        await drag.dropping?.value
        #expect(drag.isIdle)
        #expect(!window.children(of: "").contains { $0.name == "Trip.md" })
        await window.deactivate()
    }

    /// The open note, named after its first line, isn't renamed while a drag out carries it, however its pause comes
    /// round, so the drag carries a path that's there; it is once the drag ends.
    @Test
    func theOpenNoteIsNamedOnlyOnceTheDragOutEnds() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let drag = Self.drag(window)

        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.autoNameTimer?.cancel()
        Self.start(drag, "Untitled.md")
        let handOff = try #require(drag.handOff())
        await drag.dropping?.value
        // Its pause had come round as the drag began, and naming it was still under way.
        await window.autoName()
        #expect(window.openFile == "Untitled.md")

        drag.handOffEnded(handOff, operation: .copy)
        try await pauses(in: app) { window.openFile == "Trip Plans.md" }
        await window.deactivate()
    }

    /// A release the monitor sees while handed off is one no session took, which ends it, as AppKit's session ending
    /// does, whatever it did; AppKit's events go on to their views meanwhile.
    @Test
    func aReleaseOrTheSessionEndsTheHandOff() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trip.md": "# Trip\n"])
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let drag = Self.drag(window)

        Self.start(drag, "Trip.md")
        _ = try #require(drag.handOff())
        #expect(window.naming.holds == 1, "The open note's naming waits")
        for type in [NSEvent.EventType.leftMouseDragged, .flagsChanged] {
            #expect(sidebarDragMonitorAction(eventType: type, keyCode: 0, state: drag.state, originatesInWindow: true) == .passThrough)
        }
        drag.monitorMouseUp(at: .zero)
        try await waitUntil { drag.isIdle }
        #expect(window.naming.holds == 0)

        // Torn down as the window loses focus, AppKit's session still carries the note, until it ends or a new press.
        Self.start(drag, "Trip.md")
        let left = try #require(drag.handOff())
        drag.teardown()
        #expect(drag.isIdle && window.naming.holds == 1)
        Self.start(drag, "Trip.md")
        #expect(window.naming.holds == 1)
        drag.handOffEnded(left, operation: [])
        #expect(window.naming.holds == 1, "The new drag's")
        let handOff = try #require(drag.handOff())
        drag.teardown()
        Self.start(drag, "Welcome.md")
        #expect(window.naming.holds == 0)
        drag.teardown()

        Self.start(drag, "Trip.md")
        let last = try #require(drag.handOff())
        drag.handOffEnded(handOff, operation: [])
        #expect(window.naming.holds == 1)
        drag.handOffEnded(last, operation: [])
        #expect(drag.isIdle && drag.isSourceEnabled("Trip.md") && !drag.isDragged("Trip.md") && window.naming.holds == 0)
        await window.deactivate()
    }

    /// A file reference URL an app puts on the pasteboard (`/.file/id=…`) reads back as the file's path, which the
    /// drop's folder and name checks need.
    @Test
    func aFileReferenceOnThePasteboardReadsAsItsPath() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("# Note\n", to: "Note.md")
        // Through Core Foundation: Swift's URL bridges a reference back to a path.
        let referenceURL = try #require(CFURLCreateFileReferenceURL(nil, file as CFURL, nil)?.takeRetainedValue())
        let reference = CFURLGetString(referenceURL) as String
        #expect(reference.contains("/.file/id="))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(reference, forType: .fileURL)
        #expect(pasteboard.writeObjects([item]))
        #expect(SidebarPasteboard.payload(on: pasteboard).files.map(\.canonicalFilePath) == [file.canonicalFilePath])
    }

    /// A symbolic link dropped with the folder it leads into goes as itself, not as part of that folder.
    @Test
    func aLinkDroppedWithTheFolderItLeadsIntoGoesToo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        _ = try outside.write("png", to: "assets/p.png")
        let link = outside.url.appendingPathComponent("pic.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "assets/p.png")
        let notes = try Self.notes(in: app, files: [:])
        let window = await app.window(.internal(.notes))
        let drag = Self.drag(window)
        let payload = SidebarDropPayload(files: [outside.url.appendingPathComponent("assets"), link])

        #expect(Self.nativeDrop(drag, payload, over: nil, allowing: Self.finderMask))
        await drag.dropping?.value

        #expect(window.error == nil)
        let type = try FileManager.default.attributesOfItem(atPath: notes.appendingPathComponent("pic.png").path)[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.url.path).isEmpty)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("assets/p.png").path))
        await window.deactivate()
    }
}
