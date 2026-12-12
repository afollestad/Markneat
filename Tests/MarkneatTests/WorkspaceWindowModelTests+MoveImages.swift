import Foundation
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A note's move through the window taking its images along (`AssetAwareMover.unshared`): only once every open note's
/// typing is on disk, as what's typed in one counts.
extension WorkspaceWindowModelTests {
    /// A note's move counts what's typed in an open note, unsaved, as showing its image, which then stays where it is.
    @Test
    func aMoveCountsAnOpenNotesUnsavedTypingAsShowingItsImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("![p](assets/p.png)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try FileTransferImages.png.write(to: folder.appendingPathComponent("assets/p.png"))
        try Data("# Other\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open("Other.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Other\n\n![p](assets/p.png)\n")
        document.editor.onTextChange?()

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/p.png").path))
        await window.deactivate()
    }

    /// A note whose unsaved edits won't save, being in conflict, may show any image: none moves with a note. So too for
    /// one open through a folder linked into the workspace, which the window hands on though its place is elsewhere.
    @Test(arguments: ["Other.md", "Shared/Other.md"])
    func aMoveTakesNoImageWhileANoteWontSave(_ path: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("![p](assets/p.png)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try FileTransferImages.png.write(to: folder.appendingPathComponent("assets/p.png"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Shared"), withDestinationURL: try outside.folder("Shared"))
        let other = folder.appendingPathComponent(path)
        try Data("# Other\n".utf8).write(to: other)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.open(path)
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        let session = try #require(document.session)
        document.editor.load("# Other\n\nTyped.\n")
        document.editor.onTextChange?()
        await document.commitPendingText()
        try Data("# Changed elsewhere\n".utf8).write(to: other)
        await session.checkDisk()
        #expect(session.hasConflict)

        await asOneEvent(manager) { await window.transfer("Trip.md", into: "Archive", copying: false) }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/Trip.md").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/p.png").path))
        await window.deactivate()
    }

    /// Typing in an open note that names no image is saved before the move, so the image only the moving note shows
    /// still goes with it.
    @Test
    func aMoveSavesTypingThatNamesNoImageAndTakesTheImage() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        try Data("![p](assets/p.png)\n".utf8).write(to: folder.appendingPathComponent("Trip.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try FileTransferImages.png.write(to: folder.appendingPathComponent("assets/p.png"))
        try Data("# Other\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let window = await app.window(.internal(.notes))
        await window.open("Other.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Other\n\nTyped.\n")
        document.editor.onTextChange?()

        await window.transfer("Trip.md", into: "Archive", copying: false)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Archive/assets/p.png").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("assets/p.png").path))
        await window.deactivate()
    }
}

/// An image file's bytes, for tests whose image only needs to be one.
private enum FileTransferImages {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
}
