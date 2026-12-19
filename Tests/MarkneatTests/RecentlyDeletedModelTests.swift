import Foundation
@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@MainActor
struct RecentlyDeletedModelTests {
    @Test
    func restoringShowsTheItemInItsWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        let window = await app.window(.internal(.notes))
        let root = try #require(window.root)
        try trash.trash(root.appendingPathComponent("Welcome.md"))
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()
        #expect(model.items.map(\.name) == ["Welcome.md"])

        await model.restore(try #require(model.items.first))
        #expect(model.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Welcome.md").path))
        #expect(window.selectedPath == "Welcome.md")
        #expect(window.openFile == "Welcome.md")
        await window.deactivate()
    }

    @Test
    func restoringAFolderSelectsItAndLeavesTheOpenNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        let root = try #require(app.services.root(of: .internal(.notes)))
        let projects = root.appendingPathComponent("Projects.md")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        try Data().write(to: projects.appendingPathComponent("Plan.md"))
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        try trash.trash(projects)
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()

        await model.restore(try #require(model.items.first))
        #expect(window.selectedPath == "Projects.md")
        #expect(window.openFile == "Welcome.md")
        await window.deactivate()
    }

    @Test
    func restoringANoteBringsItsImagesBackIntoItsWindow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        app.services.settings.update { $0.showsAllFiles = true }
        let root = try #require(app.services.root(of: .internal(.notes)))
        let note = root.appendingPathComponent("Trip.md")
        try Data("![p](assets/p.png)".utf8).write(to: note)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("p".utf8).write(to: root.appendingPathComponent("assets/p.png"))
        try Data("o".utf8).write(to: root.appendingPathComponent("assets/other.png"))
        let window = await app.window(.internal(.notes))
        await window.reveal(folder: "assets")
        try FileOperations(trash: trash).moveToTrash(note, root: root, unsaved: [])
        await window.load("assets")
        #expect(window.children(of: "assets").map(\.name) == ["other.png"])
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()

        await model.restore(try #require(model.items.first))
        #expect(window.children(of: "assets").map(\.name) == ["other.png", "p.png"])
        await window.deactivate()
    }

    @Test
    func restoringANoteThatCantLinkANumberedImageSaysSo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        let root = try #require(app.services.root(of: .internal(.notes)))
        let note = root.appendingPathComponent("Trip.md")
        try Data("![p](assets/p.png)".utf8).write(to: note)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("p".utf8).write(to: root.appendingPathComponent("assets/p.png"))
        let trashed = try #require(try FileOperations(trash: trash).moveToTrash(note, root: root, unsaved: []))
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: trashed.url.path)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: root.appendingPathComponent("assets/p.png"))
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()

        await model.restore(try #require(model.items.first))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/p-2.png").path))
        #expect(model.error?.title == "Some Links Weren't Updated")
    }

    @Test
    func anItemWhoseFolderIsGoneSaysSo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        let root = try #require(app.services.root(of: .internal(.notes)))
        let projects = root.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        try Data().write(to: projects.appendingPathComponent("Plan.md"))
        try trash.trash(projects.appendingPathComponent("Plan.md"))
        try trash.trash(projects)
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()
        #expect(model.folders == Set(model.items.filter { $0.name == "Projects" }.map(\.id)))

        await model.restore(try #require(model.items.first { $0.name == "Plan.md" }))
        #expect(model.error?.message == "The folder it was in, “Projects”, is gone. Restore that folder first, if it's here.")
        #expect(model.items.count == 2)
    }

    @Test
    func aFilesFolderOutOfReachIsntCalledGone() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = RecentlyDeletedTrash(
            directory: folder.url.appendingPathComponent("Recently Deleted"),
            ownRoot: app.profile.applicationSupportDirectory,
            provider: RefusingTrash()
        )
        try trash.trash(try folder.write("", to: "Files/Projects/Plan.md"))
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Files/Projects"))
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()
        let item = try #require(model.items.first)

        await model.restore(item)
        #expect(model.error?.message == "Markneat can't reach the folder it was in, “Projects”. Open that folder again, then restore it.")
        app.services.recents.noteOpened(.folder(at: folder.url.appendingPathComponent("Files")))
        await model.restore(item)
        #expect(model.error?.message == "The folder it was in, “Projects”, is gone. Restore that folder first, if it's here.")
    }

    @Test
    func aDeletedWorkspaceComesBackAsANewOneAndOpens() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = recentlyDeleted(in: folder, app: app)
        let deleted = try app.services.workspaces.create(named: "Trip: Spain")
        let trip = try #require(app.services.workspaces.directory(for: deleted.id))
        try Data("# Packing\n".utf8).write(to: trip.appendingPathComponent("Packing.md"))
        try trash.trash(trip)
        try app.services.workspaces.delete(deleted.id)
        let model = RecentlyDeletedModel(services: app.services, trash: trash)
        model.load()
        let item = try #require(model.items.first)
        #expect(model.origin(of: item) == "iCloud workspace")

        await model.restore(item)
        let restored = try #require(app.services.workspaces.workspaces.first { $0.name == "Trip: Spain" })
        #expect(app.opened.workspaces == [.internal(restored.id)])
        let root = try #require(app.services.workspaces.directory(for: restored.id))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Packing.md").path))
        #expect(model.items.isEmpty)
    }

    private func recentlyDeleted(in folder: TemporaryFolder, app: TestApp) -> RecentlyDeletedTrash {
        RecentlyDeletedTrash(
            directory: folder.url.appendingPathComponent("Recently Deleted"),
            ownRoot: app.profile.applicationSupportDirectory,
            provider: SystemTrash()
        )
    }
}

private struct RefusingTrash: FileTrashing {
    func trash(_ url: URL) throws -> URL? {
        throw CocoaError(.featureUnsupported)
    }
}
