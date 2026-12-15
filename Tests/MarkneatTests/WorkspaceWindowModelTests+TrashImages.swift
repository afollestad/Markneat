import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A note moved to the Trash through the window taking the images only it shows (`FileOperations.moveToTrash`), and
/// bringing them back on Undo.
extension WorkspaceWindowModelTests {
    /// Also in a folder linked into the workspace, whose items the window doesn't reach by their URLs.
    @Test(arguments: ["", "Linked"])
    func aNotesImagesGoToTheTrashWithItAndComeBackOnUndo(_ place: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        let folder = place.isEmpty ? root : try outside.folder(place)
        if !place.isEmpty {
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(place), withDestinationURL: folder)
        }
        let image = try writeTrip(in: folder)
        let assets = WorkspaceWindowModel.join(place, "assets")
        app.services.settings.update { $0.showsAllFiles = true }
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.reveal(folder: assets)
        #expect(window.children(of: assets).map(\.name) == ["p.png"])

        await asOneEvent(manager) { await window.moveToTrash(WorkspaceWindowModel.join(place, "Trip.md")) }
        #expect(!FileManager.default.fileExists(atPath: image.path))
        #expect(window.children(of: assets).isEmpty)

        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: image.path))
        #expect(window.children(of: assets).map(\.name) == ["p.png"])

        await settle(window) { manager.redo() }
        #expect(!FileManager.default.fileExists(atPath: image.path))
        await window.deactivate()
    }

    @Test
    func aTrashCountsAnOpenNotesUnsavedTypingAsShowingItsImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let image = try writeTrip(in: folder)
        try Data("# Other\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open("Other.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Other\n\n![p](assets/p.png)\n")
        document.editor.onTextChange?()

        await asOneEvent(manager) { await window.moveToTrash("Trip.md") }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("Trip.md").path))
        #expect(FileManager.default.fileExists(atPath: image.path))
        await window.deactivate()
    }

    @Test
    func anUndoThatCantLinkANumberedImageSaysSo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let image = try writeTrip(in: folder)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("Trip.md") }
        try Data("p".utf8).write(to: image)
        let trip = folder.appendingPathComponent("Trip.md")

        // Locked where it waits, so it comes back locked.
        let trash = app.profile.applicationSupportDirectory.appendingPathComponent("Trash")
        let trashed = try #require(try FileManager.default.subpathsOfDirectory(atPath: trash.path).first { $0.hasSuffix("Trip.md") })
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: trash.appendingPathComponent(trashed).path)
        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/p-2.png").path))
        #expect(try contents(of: trip) == "![p](assets/p.png)\n")
        #expect(window.error?.title == "Some Links Weren't Updated")
        await window.deactivate()
    }

    /// `Trip.md`, showing `assets/p.png`, which no other note shows; the image's URL.
    func writeTrip(in folder: URL) throws -> URL {
        try Data("![p](assets/p.png)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        let image = folder.appendingPathComponent("assets/p.png")
        try Data("p".utf8).write(to: image)
        return image
    }
}
