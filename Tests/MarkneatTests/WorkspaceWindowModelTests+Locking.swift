import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Locking and unlocking notes from a window, and what asks for the password first.
extension WorkspaceWindowModelTests {
    private func write(_ text: String, to name: String, in app: TestApp) throws -> URL {
        let url = try #require(app.services.workspaces.directory(for: .notes)).appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Answers the window's next sheet with `act`, then closes it as the person would or, if `closesItself`, waits for it
    /// to close.
    func answerSheet(_ window: WorkspaceWindowModel, closesItself: Bool = false, _ act: () async throws -> Void) async throws -> WorkspaceSheet {
        try await waitUntil { window.sheet != nil }
        let sheet = try #require(window.sheet)
        try await act()
        if closesItself {
            try await waitUntil { window.sheet == nil }
        }
        window.sheet = nil
        window.sheetClosed()
        return sheet
    }

    @Test
    func lockingANoteSetsAPasswordFirstThenSaysWhatStaysReadable() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png) ![](b.png)\n", to: "Secret.md", in: app)
        _ = try write("![](b.png)\n", to: "Plain.md", in: app)
        _ = try (write("a", to: "a.png", in: app), write("b", to: "b.png", in: app))
        let window = await app.window(.internal(.notes))

        let cancelled = Task { await window.changeLock(of: "Secret.md") }
        #expect(try await answerSheet(window) {} == .setNotesPassword)
        await cancelled.value
        #expect(window.confirmation == nil)

        let locking = Task { await window.changeLock(of: "Secret.md") }
        _ = try await answerSheet(window, closesItself: true) { try await app.services.notes.setPassword("one", hint: nil) }
        await locking.value
        #expect(window.confirmation == .lockNote("Secret.md", readableImages: 1))
        #expect(!MarkdownFileStore.isLocked(url))
        window.confirmation = nil
        await window.lockNote("Secret.md", readableImages: 1)
        #expect(window.error == nil)
        #expect(MarkdownFileStore.isLocked(url))
        #expect(window.isLocked("Secret.md"))
        #expect(!window.isLocked("Plain.md"))
        #expect(window.lockTitle(for: "Secret.md") == "Remove Lock")

        await app.services.notes.relock()
        let removing = Task { await window.changeLock(of: "Secret.md") }
        guard case .unlockNotes(let request) = try await answerSheet(window, { _ = try await app.services.notes.unlock("one") }) else {
            Issue.record("Another sheet")
            return
        }
        #expect(request.note == url)
        await removing.value
        #expect(!MarkdownFileStore.isLocked(url))
        await window.deactivate()
    }

    @Test
    func aNewLockedNoteIsSealedFromTheStartAndNeverNamedAfterItsText() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))
        let making = Task { await window.newFile(isLocked: true) }
        let sheet = try await answerSheet(window, closesItself: true) { _ = try await app.services.notes.unlock("one") }
        #expect(sheet == .unlockNotes(NotesUnlockRequest(note: nil, reason: "Unlock your notes to make another.")))
        await making.value
        let path = try #require(window.openFile)
        let document = try #require(window.document)
        try await waitUntil { document.session?.phase == .ready }
        #expect(path == "Untitled.md")
        #expect(document.session?.isProtected == true)
        #expect(!app.services.workspaceState.isAutoNamed(path, in: window.workspace))
        #expect(window.isLocked(path))
        await window.deactivate()
    }

    @Test
    func anUntitledNoteKeepsItsNameOnceLocked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try await app.services.notes.setPassword("one", hint: nil)
        let window = await app.window(.internal(.notes))
        await window.newFile()
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Secret plans\n")
        document.editor.onTextChange?()
        await window.askToLock("Untitled.md")
        #expect(window.confirmation == .lockNote("Untitled.md", readableImages: 0))
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        await window.lockNote("Untitled.md", readableImages: 0)
        window.confirmation = nil
        await window.autoName()
        #expect(window.openFile == "Untitled.md")
        #expect(!app.services.workspaceState.isAutoNamed("Untitled.md", in: window.workspace))
        await window.deactivate()
    }

    @Test
    func theLockCommandLeavesANoteBehindAnIPhonesListAlone() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        _ = try write("Sunscreen\n", to: "Secret.md", in: app)
        let window = await app.window(.internal(.notes))
        await window.open("Secret.md")
        window.select(nil)
        #expect(window.lockCommandPath == "Secret.md")
        window.hidesEditor = true
        #expect(window.lockCommandPath == nil)
        await window.deactivate()
    }

    @Test
    func lockingANoteNoWindowShowsClearsItsRowTagsAndSearchMatches() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("---\ntags: [beach]\n---\n\nSunscreen\n", to: "Secret.md", in: app)
        let window = await app.window(.internal(.notes))
        let index = try #require(window.tagIndex)
        try await waitUntil { index.isComplete }
        let node = try #require(window.node(at: "Secret.md"))
        await window.readSummaries()
        window.searchQuery = "sunscreen"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.searchResults.isEmpty }
        #expect(window.tags(for: node)?.tags == ["beach"])

        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        try await app.services.notes.lock(url, in: #require(window.root))
        #expect(window.summary(for: node)?.state == .empty)
        #expect(window.summary(for: node)?.isLocked == true)
        #expect(window.tags(for: node)?.tags.isEmpty != false)
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { window.searchResults.isEmpty && !window.isSearching }
        await window.deactivate()
    }

    @Test
    func movingALockedNoteAsksForItsPasswordOrGoesWithoutIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        _ = try write("a", to: "a.png", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))

        let cancelled = Task { await window.transfer("Secret.md", into: "Trips", copying: false) }
        _ = try await answerSheet(window) {}
        await cancelled.value
        #expect(FileManager.default.fileExists(atPath: url.path))

        let moving = Task { await window.transfer("Secret.md", into: "Trips", copying: false) }
        _ = try await answerSheet(window) { _ = try await app.services.notes.unlock("one") }
        await moving.value
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Trips/a.png").path))

        await app.services.notes.relock()
        let skipping = Task { await window.transfer("Trips/Secret.md", into: "", copying: false) }
        _ = try await answerSheet(window) { window.skipUnlocking() }
        await skipping.value
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("a.png").path))

        // Another sheet is up, so nothing can ask: the last answer isn't this one's.
        window.sheet = .setNotesPassword
        await window.transfer("Secret.md", into: "Trips", copying: false)
        #expect(FileManager.default.fileExists(atPath: url.path))
        await window.deactivate()
    }

    @Test
    func anUndoALockRefusesWaitsForTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        _ = try write("a", to: "a.png", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.transfer("Secret.md", into: "Trips", copying: false)

        await app.services.notes.relock()
        undo.undo()
        await window.lastFileUndo?.value
        #expect(window.error?.message.contains("“Secret.md” is locked") == true)
        #expect(undo.canUndo)
        #expect(!undo.canRedo)

        _ = try await app.services.notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(undo.canRedo)
        await window.deactivate()
    }

    @Test
    func sharingALockedNoteWarnsFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("Text\n", to: "Secret.md", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: url.deletingLastPathComponent())
        let window = await app.window(.internal(.notes))
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        await window.shareOpenFile()
        #expect(window.confirmation == .shareLockedNote("Secret.md"))
        #expect(app.system.sharingPickers.isEmpty)
        window.confirmation = nil
        await window.confirmShareLockedNote()
        #expect(app.system.sharingPickers.count == 1)
        await window.deactivate()
    }

    /// A group of steps undone in part couldn't be undone again.
    @Test
    func undoingADropOfALockedNoteAndAnotherLeavesBothUntilTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("Text\n", to: "Secret.md", in: app)
        let plain = try write("Text\n", to: "Plain.md", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.drop([.here("Secret.md"), .here("Plain.md")], into: "Trips", copying: false)

        await app.services.notes.relock()
        undo.undo()
        await window.lastFileUndo?.value
        #expect(!FileManager.default.fileExists(atPath: plain.path))
        #expect(undo.canUndo)
        _ = try await app.services.notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: plain.path) && FileManager.default.fileExists(atPath: url.path))
        await window.deactivate()
    }

    @Test
    func redoingAMoveOfANoteLockedSinceWaitsForTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        _ = try write("a", to: "a.png", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.transfer("Secret.md", into: "Trips", copying: false)
        undo.undo()
        await window.lastFileUndo?.value

        await app.services.notes.relock()
        undo.redo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(undo.canRedo && !undo.canUndo)
        _ = try await app.services.notes.unlock("one")
        undo.redo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Trips/a.png").path))
        await window.deactivate()
    }

    @Test
    func undoingATagOfANoteLockedSinceWaitsForTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("Text\n", to: "Secret.md", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: url.deletingLastPathComponent())
        let sealed = try Data(contentsOf: url)
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.addTag("travel", to: "Secret.md")
        #expect(try Data(contentsOf: url) != sealed)

        await app.services.notes.relock()
        undo.undo()
        await window.lastFileUndo?.value
        #expect(undo.canUndo && !undo.canRedo)
        _ = try await app.services.notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(undo.canRedo)
        let key = try #require(app.services.notes.key)
        #expect(try MarkdownFileStore.read(url, keys: NoteKeyring([key])).source.bytes.elementsEqual(Data("Text\n".utf8)))
        await window.deactivate()
    }

    /// The popover would say it has none.
    @Test
    func aLockedNotesTagsChangeOnlyInItsEditor() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("Text\n", to: "Secret.md", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: url.deletingLastPathComponent())
        let window = await app.window(.internal(.notes))
        let node = try #require(window.node(at: "Secret.md"))
        try await waitUntil { window.isLocked("Secret.md") }
        #expect(!window.canEditTags(of: node))
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        #expect(window.canEditTags(of: node))
        await app.services.notes.relock()
        #expect(!window.canEditTags(of: node))
        await window.deactivate()
    }

    @Test
    func undoingAnImportOfALockedNoteAndAnotherLeavesBothUntilTheUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let locked = try outside.write("Text\n", to: "Secret.md")
        let plain = try outside.write("Text\n", to: "Plain.md")
        let notes = app.services.notes
        try await notes.setPassword("one", hint: nil)
        let key = try #require(notes.key)
        try await FileWork.offMain { try MarkdownFileStore.lock(locked, with: key) }
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        await window.drop([.outside(locked), .outside(plain)], into: "", copying: false)
        #expect(!FileManager.default.fileExists(atPath: plain.path))

        await notes.relock()
        undo.undo()
        await window.lastFileUndo?.value
        #expect(!FileManager.default.fileExists(atPath: plain.path))
        _ = try await notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: plain.path) && FileManager.default.fileExists(atPath: locked.path))
        await window.deactivate()
    }

    @Test
    func redoingACopyMadeWithoutUnlockingNeedsNoUnlock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        let copying = Task { await window.transfer("Secret.md", into: "Trips", copying: true) }
        _ = try await answerSheet(window) { window.skipUnlocking() }
        await copying.value
        let copy = root.appendingPathComponent("Trips/Secret.md")
        #expect(FileManager.default.fileExists(atPath: copy.path))
        undo.undo()
        await window.lastFileUndo?.value
        #expect(!FileManager.default.fileExists(atPath: copy.path))
        undo.redo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: copy.path))
        await window.deactivate()
    }

    @Test
    func lockingASharedNoteWarnsOfThePasswordPeopleWillNeed() {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
        )
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        #expect(!window.lockQuestion("Note.md", readableImages: 0).contains("share"))
        sync.sharedNotes = [.notes: ["Note.md": ShareAudience(people: 1, byLink: false)]]
        #expect(window.lockQuestion("Note.md", readableImages: 0).contains("People you share it with"))
    }

    @Test
    func trashingALockedNoteAsksForItsPasswordSoItsImagesGoToo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("![](a.png)\n", to: "Secret.md", in: app)
        let image = try write("a", to: "a.png", in: app)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: url.deletingLastPathComponent())
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo

        let cancelled = Task { await window.moveToTrash("Secret.md") }
        _ = try await answerSheet(window) {}
        await cancelled.value
        #expect(FileManager.default.fileExists(atPath: url.path))

        let trashing = Task { await window.moveToTrash("Secret.md") }
        _ = try await answerSheet(window, closesItself: true) { _ = try await app.services.notes.unlock("one") }
        await trashing.value
        #expect(!FileManager.default.fileExists(atPath: url.path) && !FileManager.default.fileExists(atPath: image.path))

        undo.undo()
        await window.lastFileUndo?.value
        await app.services.notes.relock()
        undo.redo()
        await window.lastFileUndo?.value
        #expect(undo.canRedo && FileManager.default.fileExists(atPath: url.path))

        let skipping = Task { await window.moveToTrash("Secret.md") }
        _ = try await answerSheet(window) { window.skipUnlocking() }
        await skipping.value
        #expect(!FileManager.default.fileExists(atPath: url.path) && FileManager.default.fileExists(atPath: image.path))
        await window.deactivate()
    }

    /// Undone while it's shut, its links would stay on the name that went, with nothing left to undo.
    @Test(arguments: [false, true])
    func undoingWhatALockedNotesLinksFollowedWaitsForTheUnlock(moves: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let url = try write("[Plan](Plan.md)\n", to: "Secret.md", in: app)
        let plan = try write("Plan\n", to: "Plan.md", in: app)
        let root = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: root)
        let window = await app.window(.internal(.notes))
        let undo = UndoManager()
        window.undoManagerOverride = undo
        if moves {
            await window.transfer("Plan.md", into: "Trips", copying: false)
        } else {
            window.beginRename("Plan.md")
            await window.endRename("Plan.md", to: "Trip.md")
        }
        #expect(!FileManager.default.fileExists(atPath: plan.path))

        await app.services.notes.relock()
        undo.undo()
        await window.lastFileUndo?.value
        #expect(undo.canUndo && !FileManager.default.fileExists(atPath: plan.path))
        _ = try await app.services.notes.unlock("one")
        undo.undo()
        await window.lastFileUndo?.value
        #expect(FileManager.default.fileExists(atPath: plan.path))
        let text = try MarkdownFileStore.read(url, keys: app.services.noteKeys).source.bytes
        #expect(text.elementsEqual(Data("[Plan](Plan.md)\n".utf8)))
        await window.deactivate()
    }
}
