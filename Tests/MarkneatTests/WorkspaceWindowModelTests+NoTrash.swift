import Foundation
import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Deleting where there's no Trash, as on some network volumes: `FileManager.trashItem` refuses, and leaves the item.
extension WorkspaceWindowModelTests {
    @Test
    func aNoteWithNoTrashToGoToIsDeletedOnceAsked() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let folder = try #require(app.services.workspaces.directory(for: .notes))
        let image = try writeTrip(in: folder)
        let trip = folder.appendingPathComponent("Trip.md")
        app.services.settings.update { $0.showsAllFiles = true }
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await window.reveal(folder: "assets")
        await window.open("Trip.md")

        await asOneEvent(manager) { await window.moveToTrash("Trip.md") }
        #expect(window.confirmation == .deleteForGood("Trip.md", withImages: true))
        #expect(window.error == nil)
        #expect(try contents(of: trip) == "![p](assets/p.png)\n")
        #expect(window.openFile == "Trip.md", "It opens again, for Cancel")
        let question = window.deletionQuestion("Trip.md", withImages: true)
        #expect(question.title == "Delete “Trip.md” Immediately?")
        #expect(question.message == "There's no Trash where it's stored. Images only it shows go too. You can't undo this.")
        #expect(window.deletionQuestion("Trip.md", withImages: false).message == "There's no Trash where it's stored. You can't undo this.")

        window.cancelConfirmation()
        await asOneEvent(manager) { await window.deleteForGood("Trip.md") }
        #expect(!FileManager.default.fileExists(atPath: trip.path))
        #expect(!FileManager.default.fileExists(atPath: image.path))
        #expect(window.openFile == nil && window.selectedPath == nil)
        #expect(!window.children(of: "").contains { $0.name == "Trip.md" })
        #expect(window.children(of: "assets").isEmpty)
        // Nothing to bring back; a step here would say it's gone.
        await settle(window) { manager.undo() }
        #expect(window.error == nil && window.confirmation == nil)
        await window.deactivate()
    }

    @Test
    func aFolderWithNoTrashToGoToKeepsItsSelectionAndIsDeletedWhole() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trips/One.md": "1\n", "Trips/Far/Two.md": "2\n"])
        let window = await app.window(.internal(.notes))
        await window.open("Trips/One.md")
        window.selectedPath = "Trips"

        await window.moveToTrash("Trips")
        #expect(window.confirmation == .deleteForGood("Trips", withImages: false))
        #expect(window.openFile == "Trips/One.md" && window.selectedPath == "Trips")
        #expect(window.deletionQuestion("Trips", withImages: false).message
            == "There's no Trash where it's stored. Everything in it goes too. You can't undo this.")
        window.cancelConfirmation()

        await window.deleteForGood("Trips")
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips").path))
        #expect(window.openFile == nil)
        await window.deactivate()
    }

    /// Left locked, its images can't be told, and stay.
    @Test
    func aLockedNotesQuestionSaysNothingOfImages() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Secret.md": "1\n"])
        let key = try await NoteKey.derive(from: "password", parameters: .random())
        try await FileWork.onQueue { try MarkdownFileStore.lock(notes.appendingPathComponent("Secret.md"), with: key) }
        let window = await app.window(.internal(.notes))

        let trashing = Task { await window.moveToTrash("Secret.md") }
        try await waitUntil { window.sheet != nil }
        window.skipUnlocking()
        window.sheetClosed()
        await trashing.value
        #expect(window.confirmation == .deleteForGood("Secret.md", withImages: false))
        await window.deactivate()
    }

    @Test
    func aQuestionAlreadyUpStaysAndWhatElseFailedIsReported() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["One.md": "1\n", "Two.md": "2\n", "Archive/X.md": "x\n"])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("One.md", into: "Archive", copying: true) }

        let question = WorkspaceConfirmation.deleteForGood("One.md", withImages: true)
        window.confirmation = question

        await settle(window) { manager.undo() }
        #expect(window.confirmation == question)
        #expect(window.error?.title == "Couldn't Undo Copy")
        #expect(manager.canUndo)

        window.error = nil
        await asOneEvent(manager) { await window.moveToTrash("Two.md") }
        #expect(window.confirmation == question)
        #expect(window.error?.title == "Couldn't Move “Two.md” to the Trash")
        await window.deactivate()
    }

    @Test
    func aFolderDeletedInPartShowsWhatsLeft() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let files = (1...9).map { "Trips/Far/Day \($0).md" }
        let notes = try Self.notes(in: app, files: Dictionary(uniqueKeysWithValues: files.map { ($0, "x\n") }))
        let kept = notes.appendingPathComponent(files[4]).path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: kept)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: kept) }
        let window = await app.window(.internal(.notes))
        await window.reveal(folder: "Trips/Far")
        try #require(window.children(of: "Trips/Far").count == 9)

        await window.deleteForGood("Trips")
        let left = try FileManager.default.contentsOfDirectory(atPath: notes.appendingPathComponent("Trips/Far").path)
        try #require(left.contains("Day 5.md") && left.count < files.count, "Some go before the one that won't")
        #expect(Set(window.children(of: "Trips/Far").map(\.name)) == Set(left))
        #expect(window.error?.message.hasSuffix("Some of what was in it may be gone already.") == true)
        await window.deactivate()
    }

    @Test(arguments: [false, true])
    func aCopyDeletedInPartShowsWhatsLeft(isDropped: Bool) async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let names = (1...9).map { "Trips/Day \($0).md" }
        let notes = try Self.notes(in: app, files: Dictionary(uniqueKeysWithValues: (names + ["Archive/X.md"]).map { ($0, "x\n") }))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        if isDropped {
            _ = try names.map { try outside.write("x\n", to: $0) }
            let folder = outside.url.appendingPathComponent("Trips")
            await asOneEvent(manager) { await window.drop([.outside(folder)], into: "Archive", copying: true) }
        } else {
            await asOneEvent(manager) { await window.transfer("Trips", into: "Archive", copying: true) }
        }
        let landed = notes.appendingPathComponent("Archive/Trips")
        let kept = landed.appendingPathComponent("Day 5.md").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: kept)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: kept) }
        await window.reveal(folder: "Archive/Trips")
        await window.open("Archive/Trips/Day 5.md")

        await settle(window) { manager.undo() }
        guard case .undoForGood(let name, let registered) = window.confirmation else {
            Issue.record("Asked \(String(describing: window.confirmation))")
            return
        }
        window.selectedPath = "Archive/Trips"
        await settle(window) { window.undoForGood(name, registered: registered) }
        let left = try FileManager.default.contentsOfDirectory(atPath: landed.path)
        try #require(left.contains("Day 5.md") && left.count < names.count, "Some go before the one that won't")
        #expect(Set(window.children(of: "Archive/Trips").map(\.name)) == Set(left))
        #expect(window.openFile == "Archive/Trips/Day 5.md" && window.selectedPath == "Archive/Trips")
        #expect(window.error != nil)
        await window.deactivate()
    }

    @Test
    func aNoteWhoseEditsWereDiscardedOpensAgain() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        _ = try Self.notes(in: app, files: ["Trip.md": "1\n"])
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded }
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Mine\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }

        await window.moveToTrash("Trip.md")
        guard case .discardUnsavedEdits = window.confirmation else {
            Issue.record("Asked \(String(describing: window.confirmation))")
            return
        }
        window.confirmation = nil
        await window.discardUnsavedEdits(then: nil, trashing: "Trip.md")
        #expect(window.confirmation == .deleteForGood("Trip.md", withImages: true))
        #expect(window.openFile == "Trip.md")
        await window.deactivate()
    }

    /// Any other reason still says what went wrong.
    @Test
    func anItemThatWontGoOpensAgain() async throws {
        let app = TestApp(trash: NoTrash(error: CocoaError(.fileWriteNoPermission)))
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["Trip.md": "1\n"])
        let trip = notes.appendingPathComponent("Trip.md").path
        let window = await app.window(.internal(.notes))
        await window.open("Trip.md")

        await window.moveToTrash("Trip.md")
        #expect(window.confirmation == nil)
        #expect(window.error?.title == "Couldn't Move “Trip.md” to the Trash")
        #expect(window.openFile == "Trip.md")

        window.error = nil
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: trip)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: trip) }
        await window.deleteForGood("Trip.md")
        #expect(window.error?.title == "Couldn't Delete “Trip.md”")
        #expect(window.openFile == "Trip.md")
        await window.deactivate()
    }

    @Test(arguments: [WorkspaceConfirmation.deleteForGood("Untitled.md", withImages: true), .undoForGood("Copy", registered: 1)])
    func namingWaitsForTheAnswer(to question: WorkspaceConfirmation) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Trip Plans\n")
        document.editor.onTextChange?()
        window.autoNameTimer?.cancel()

        window.confirmation = question
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        window.cancelConfirmation()
        try await pauses(in: app) { window.openFile == "Trip Plans.md" }
        await window.deactivate()
    }

    /// One file copied, several dropped as one step, or one copied to another workspace.
    @Test(arguments: ["copy", "drop", "elsewhere"])
    func undoingACopyWithNoTrashToGoToAsksThenDeletesIt(_ kind: String) async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let notes = try Self.notes(in: app, files: ["One.md": "1\n", "Archive/X.md": "x\n"])
        let trips = try app.services.workspaces.create(named: "Trips")
        let elsewhere = try #require(app.services.workspaces.directory(for: trips.id))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        var landed = [notes.appendingPathComponent("Archive/One.md")]
        switch kind {
        case "copy":
            await asOneEvent(manager) { await window.transfer("One.md", into: "Archive", copying: true) }
        case "drop":
            let files = try ["Two.md", "Three.md"].map { try outside.write("\($0)\n", to: $0) }
            landed = files.map { notes.appendingPathComponent("Archive/\($0.lastPathComponent)") }
            await asOneEvent(manager) { await window.drop(files.map { .outside($0) }, into: "Archive", copying: true) }
        default:
            landed = [elsewhere.appendingPathComponent("One.md")]
            await asOneEvent(manager) { await window.transfer("One.md", to: .workspace(.internal(trips.id), folder: ""), copying: true) }
        }
        let areThere = { landed.map { FileManager.default.fileExists(atPath: $0.path) } }
        try #require(!areThere().contains(false))

        await settle(window) { manager.undo() }
        guard case .undoForGood("Copy", let registered) = window.confirmation else {
            Issue.record("Asked \(String(describing: window.confirmation))")
            return
        }
        #expect(!areThere().contains(false) && window.error == nil)
        window.cancelConfirmation()
        #expect(manager.canUndo && !manager.canRedo, "The undo waits for another try")

        await settle(window) { window.undoForGood("Copy", registered: registered) }
        #expect(!areThere().contains(true))
        #expect(window.confirmation == nil && window.error == nil)
        #expect(!manager.canUndo && manager.canRedo)

        await settle(window) { manager.redo() }
        #expect(!areThere().contains(false))
        // Deleting for good was for that undo alone.
        await settle(window) { manager.undo() }
        #expect(!areThere().contains(false) && window.confirmation != nil)
        await window.deactivate()
    }

    @Test
    func deletingACopyForGoodNeverUndoesWhatCameAfter() async throws {
        let app = TestApp(trash: NoTrash())
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["One.md": "1\n", "Two.md": "2\n", "Archive/X.md": "x\n"])
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.transfer("One.md", into: "Archive", copying: true) }
        await settle(window) { manager.undo() }
        guard case .undoForGood("Copy", let registered) = window.confirmation else {
            Issue.record("Asked \(String(describing: window.confirmation))")
            return
        }
        await asOneEvent(manager) { await window.transfer("Two.md", into: "Archive", copying: false) }

        await settle(window) { window.undoForGood("Copy", registered: registered) }
        #expect(window.error?.title == "Couldn't Undo Copy")
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/One.md").path))
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Archive/Two.md").path))
        await window.deactivate()
    }
}

/// Refuses, as `FileManager.trashItem` does on a volume without a Trash, or with another `error`.
private struct NoTrash: FileTrashing {
    var error = CocoaError(.featureUnsupported)

    func trash(_ url: URL) throws -> URL? {
        throw error
    }
}
