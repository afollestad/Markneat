import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// The open note in a workspace folder that's a symbolic link leading out of it.
extension WorkspaceWindowModelTests {
    enum LinkedRename: CaseIterable {
        case note, folder, firstLine

        /// Where the open note is before, and where it is after.
        var paths: (String, String) {
            switch self {
            case .note: ("Linked/A.md", "Linked/New.md")
            case .folder: ("Linked/Sub/B.md", "Linked/New/B.md")
            case .firstLine: ("Linked/Untitled.md", "Linked/New.md")
            }
        }
    }

    @Test(arguments: LinkedRename.allCases)
    func aNoteInALinkedFolderStaysOpenAsItsRenamed(_ rename: LinkedRename) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        let (old, new) = rename.paths

        if rename == .firstLine {
            await window.newFile(in: "Linked")
        } else {
            window.select(old)
            await window.open(old)
        }
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        #expect(window.openFile == old)
        switch rename {
        case .note: try await window.rename(old, to: "New.md")
        case .folder: try await window.rename("Linked/Sub", to: "New")
        case .firstLine:
            type("# New\n", into: document)
            await window.autoName()
        }

        try await expectOpen(window, at: new, in: notes)
        #expect(window.document === document)
        await window.deactivate()
    }

    /// By the real path, which the link leads to.
    @Test(arguments: [("A.md", "New.md", "Linked/New.md"), ("Sub", "New", "Linked/New/B.md")])
    func aNoteInALinkedFolderStaysOpenAsAnotherAppRenamesIt(_ item: String, _ name: String, _ after: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        let old = after.replacingOccurrences(of: name, with: item)
        window.select(old)
        await window.open(old)
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        try CoordinatedFiles.move(outside.url.appendingPathComponent(item), to: outside.url.appendingPathComponent(name))
        try await expectOpen(window, at: after, in: notes)
        #expect(window.document === document)
        try await waitUntil { window.children(of: "Linked").map(\.name).contains(name) }
        #expect(!window.children(of: "Linked").map(\.name).contains(item))
        await window.deactivate()
    }

    @Test(arguments: [("A.md", "A.md"), ("Sub", "Sub/B.md")])
    func aNoteAnotherAppMovesOutOfALinkedFolderLeavesItsListing(_ item: String, _ note: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        await window.reveal("Linked/" + note).value
        #expect(window.children(of: "Linked").map(\.name).contains(item))
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }

        try CoordinatedFiles.move(outside.url.appendingPathComponent(item), to: notes.appendingPathComponent(item))
        try await expectOpen(window, at: note, in: notes)
        try await waitUntil { !window.children(of: "Linked").map(\.name).contains(item) }
        await window.deactivate()
    }

    /// Also when the name is taken, as `Top.md` is. A selected folder stays selected.
    @Test(arguments: [("New", "New/A.md"), ("Top.md", "Linked/A.md")])
    func aNoteOpensAgainOnceTheLinkItsInIsRenamed(_ name: String, _ after: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        await window.open("Linked/A.md")
        window.select("Linked")
        let document = try #require(window.document)

        _ = try? await window.rename("Linked", to: name)
        #expect(window.openFile == after)
        #expect(window.selectedPath == WorkspacePaths.parent(of: after))
        #expect(window.document !== document)
        #expect(window.document?.session?.url.standardizedFileURL == notes.appendingPathComponent(after).standardizedFileURL)
        await window.deactivate()
    }

    @Test
    func aLinkToANoteOpensAgainOnceItsRenamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        try FileManager.default.createSymbolicLink(
            at: notes.appendingPathComponent("Link.md"), withDestinationURL: outside.url.appendingPathComponent("A.md")
        )
        let window = await app.window(.internal(.notes))
        window.select("Link.md")
        await window.open("Link.md")

        #expect(try await window.rename("Link.md", to: "New.md") == "New.md")
        #expect(window.openFile == "New.md" && window.selectedPath == "New.md")
        #expect(window.document?.session?.url.lastPathComponent == "New.md")
        await window.deactivate()
    }

    @Test
    func aNotePickedAsItsLinkIsRenamedOpensThere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        await window.open("Linked/A.md")

        let rename = Task { try await window.rename("Linked", to: "New") }
        // Asked for before the task above starts.
        await window.open("Linked/Sub/B.md")
        #expect(try await rename.value == "New")
        #expect(window.openFile == "New/Sub/B.md")
        #expect(window.document?.session?.url.standardizedFileURL == notes.appendingPathComponent("New/Sub/B.md").standardizedFileURL)
        await window.deactivate()
    }

    @Test
    func aLinkKeepsItsNameWhileTheNoteInItWontSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) {
            window.beginRename("Linked")
            await window.endRename("Linked", to: "New")
        }
        await window.open("New/A.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        type("Typed.\n", into: document)
        await document.commitPendingText()
        try Data("changed elsewhere\n".utf8).write(to: outside.url.appendingPathComponent("A.md"))
        await document.session?.checkDisk()
        try #require(document.session?.hasConflict == true)

        let question = WorkspaceConfirmation.discardUnsavedEdits(file: "New/A.md", then: nil, trashing: nil)
        await settle(window) { manager.undo() }
        #expect(window.confirmation == question)
        window.confirmation = nil
        await asOneEvent(manager) {
            window.beginRename("New")
            await window.endRename("New", to: "Newer")
        }
        #expect(window.confirmation == question)
        #expect(window.openFile == "New/A.md" && window.document === document)
        #expect(window.error == nil)
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("New").path))
        await window.deactivate()
    }

    @Test(arguments: [("Top.md", "Linked"), ("Linked/A.md", "Linked/Sub"), ("Linked/Sub/B.md", "Linked"), ("Linked/A.md", "")])
    func aNoteMovedIntoWithinOrOutOfALinkedFolderStaysOpenAndPinned(_ note: String, _ folder: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        window.select(note)
        await window.open(note)
        window.setPinned(true, note)
        try await waitUntil { window.document?.isTextLoaded == true }
        let landed = WorkspaceWindowModel.join(folder, (note as NSString).lastPathComponent)

        await asOneEvent(manager) { await window.transfer(note, into: folder, copying: false) }
        try await expectOpen(window, at: landed, in: notes)
        #expect(app.services.workspaceState.isPinned(landed, in: .internal(.notes)))

        await settle(window) { manager.undo() }
        try await expectOpen(window, at: note, in: notes)
        #expect(app.services.workspaceState.isPinned(note, in: .internal(.notes)))
        await window.deactivate()
    }

    @Test
    func aNoteThatLeavesALinkedFolderForOutsideTheWorkspaceCloses() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (outside, elsewhere) = try (TemporaryFolder(), TemporaryFolder())
        defer {
            outside.cleanUp()
            elsewhere.cleanUp()
        }
        let notes = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        await window.open("Linked/A.md")
        let left = elsewhere.url.appendingPathComponent("A.md")
        try FileManager.default.moveItem(at: notes.appendingPathComponent("Linked/A.md"), to: left)

        window.openFileMoved(to: left)
        try await waitUntil { window.openFile == nil }
        await window.deactivate()
    }

    /// Undoing the copy closes it.
    @Test
    func aNoteCopiedIntoALinkedFolderShowsThere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        _ = try Self.linking(outside, in: app)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)

        await asOneEvent(manager) { await window.transfer("Top.md", into: "Linked", copying: true) }
        #expect(window.children(of: "Linked").map(\.name).contains("Top.md"))
        await window.open("Linked/Top.md")
        await settle(window) { manager.undo() }
        #expect(window.openFile == nil)
        #expect(!window.children(of: "Linked").map(\.name).contains("Top.md"))
        #expect(window.error == nil)
        await window.deactivate()
    }

    /// Waits for the note's session to follow it, then has the window hear of that, again if it has already.
    private func expectOpen(_ window: WorkspaceWindowModel, at path: String, in notes: URL) async throws {
        let url = notes.appendingPathComponent(path)
        try await waitUntil { window.document?.session?.url.standardizedFileURL == url.standardizedFileURL }
        window.openFileMoved(to: url)
        #expect(window.openFile == path)
        #expect(window.selectedPath == path)
        #expect(window.error == nil)
    }

    /// The Notes workspace, with `Top.md` and `Linked`, a link to `outside`, which holds `A.md` and `Sub/B.md`.
    private static func linking(_ outside: TemporaryFolder, in app: TestApp) throws -> URL {
        _ = try outside.write("a\n", to: "A.md")
        _ = try outside.write("b\n", to: "Sub/B.md")
        let notes = try notes(in: app, files: ["Top.md": "top\n"])
        try FileManager.default.createSymbolicLink(at: notes.appendingPathComponent("Linked"), withDestinationURL: outside.url)
        return notes
    }
}
