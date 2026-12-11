import Foundation
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit

/// A note another person shares with this account, placed by `placeSharedNote(in:)`: its lock, its mark, and leaving it.
extension WorkspaceWindowModelTests {
    private static let receivedRoot = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "file-plan")

    /// Says the share of `placeSharedNote(in:)`'s note lets this account view it only, or edit it too.
    private func setReadOnly(_ isReadOnly: Bool, in sync: WorkspaceSync) throws {
        let shared = try #require(sync.shared)
        let share = SyncBaseStore.Share(
            participantCount: 1, byLink: false, title: "Plan", ownerName: "Ann", isReadOnly: isReadOnly, canInvite: false
        )
        shared.store?.setShare(SyncRecordID(zone: Self.receivedRoot.zone, name: "share-plan"), share)
        shared.publishReceivedNotes()
    }

    @Test
    func aViewOnlySharedNoteLocksItsEditorAndRefusesRenamingUntilItsShareLetsItChange() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, _) = try await placeSharedNote(in: app)
        try setReadOnly(true, in: sync)
        let window = await app.window(.internal(.notes))
        window.setExpanded(true, folder: "Trips")
        await window.load("Trips")
        await window.open("Trips/Plan.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready && session.shareLock != nil }

        #expect(session.shareLock == .viewOnly(owner: "Ann"))
        #expect(!session.isEditable)
        let note = try #require(window.receivedNote(at: "Trips/Plan.md"))
        #expect(window.sharedMark(for: try #require(window.node(at: "Trips/Plan.md"))) == .received(note))
        #expect(SharedMark.received(note).label == "Shared by Ann · view only")
        window.beginRename("Trips/Plan.md")
        #expect(window.renaming == nil)
        #expect(window.error?.title == "Can't Rename “Plan.md”")
        #expect(window.error?.message == "Ann shares this note with you to view only.")
        window.error = nil
        window.beginRename("Trips/assets/p.png")
        #expect(window.renaming == nil)
        #expect(window.error?.title == "Can't Rename “p.png”")
        #expect(window.error?.message == "It belongs to “Plan”. Ann shares this note with you to view only.")
        window.error = nil

        try setReadOnly(false, in: sync)
        try await waitUntil { session.shareLock == nil }
        #expect(session.isEditable)
        #expect(window.receivedNote(at: "Trips/Plan.md").map { SharedMark.received($0).label } == "Shared by Ann")
        window.beginRename("Trips/Plan.md")
        #expect(window.renaming == "Trips/Plan.md")
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aShareLockWaitsForUncommittedEdits() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, _) = try await placeSharedNote(in: app)
        let window = await app.window(.internal(.notes))
        await window.open("Trips/Plan.md")
        let document = try #require(window.document)
        let session = try #require(document.session)
        try await waitUntil { document.isTextLoaded && session.phase == .ready }
        document.editor.load("# Plan\n\nTyped.\n")
        document.editor.onTextChange?()
        #expect(session.hasUncommittedEdits)

        try setReadOnly(true, in: sync)
        // Held, which nothing observes.
        for _ in 0..<1000 where session.heldShareLock == nil {
            await Task.yield()
        }
        #expect(session.heldShareLock == .viewOnly(owner: "Ann"))
        #expect(session.shareLock == nil)
        #expect(session.isEditable)

        await window.saveOpenFile()
        #expect(session.shareLock == .viewOnly(owner: "Ann"))
        await window.deactivate()
    }

    @Test
    func leavingASharedNoteClosesItAndTrashesItWithItsImageForGood() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try setReadOnly(false, in: sync)
        try Data("# Mine\n".utf8).write(to: notes.appendingPathComponent("Mine.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        window.setExpanded(true, folder: "Trips")
        await window.load("Trips")
        await window.open("Trips/Plan.md")
        #expect(window.trashTitle(for: "Trips/Plan.md") == "Leave Shared Note…")
        #expect(window.trashTitle(for: "Mine.md") == "Move to Trash…")
        #expect(window.trashQuestion("Trips/Plan.md") == TrashQuestion(
            title: "Leave “Plan”?",
            message: "It moves to the Trash on all your Macs, and changes to it stop reaching you. You can't undo this.",
            action: "Leave"
        ))

        await asOneEvent(manager) { await window.moveToTrash("Trips/Plan.md") }

        #expect(window.openFile == nil)
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/assets/p.png").path))
        #expect(window.node(at: "Trips/Plan.md") == nil)
        #expect(sync.receivedNotes.isEmpty)
        #expect(sync.shared?.store?.state.leaving.isEmpty == false)
        await settle(window) { manager.undo() }
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func trashingAFolderLeavesTheSharedNotesInItAndUndoBringsBackOnlyTheRest() async throws {
        let app = TestApp(sharesNotes: true)
        defer { app.cleanUp() }
        let (sync, notes) = try await placeSharedNote(in: app)
        try setReadOnly(false, in: sync)
        try Data("# Mine\n".utf8).write(to: notes.appendingPathComponent("Trips/Mine.md"))
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        #expect(window.trashQuestion("Trips") == TrashQuestion(
            title: "Move “Trips” to the Trash?",
            message: "It and everything in it move to the Trash. You'll also leave the note in it that's shared with you, which moves "
                + "to the Trash on all your Macs. You can undo this for the rest.",
            action: "Move to Trash"
        ))
        #expect(window.deleteWorkspaceMessage(.notes)
            == "Its folder and every file in it move to the Trash. You'll also leave the note in it that's shared with you.")

        await asOneEvent(manager) { await window.moveToTrash("Trips") }
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips").path))
        #expect(sync.receivedNotes.isEmpty)

        await settle(window) { manager.undo() }
        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Mine.md").path))
        #expect(!FileManager.default.fileExists(atPath: notes.appendingPathComponent("Trips/Plan.md").path))
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aDetachedSharedNoteIsLockedAndMarkedAsNoLongerShared() {
        let share = SyncRecordID(zone: Self.receivedRoot.zone, name: "share-plan")
        let note = ReceivedNote(ownerName: "Ann", isReadOnly: false, canInvite: true, isDetached: true, share: share)

        #expect(WorkspaceWindowModel.shareLock(of: note) == .detached)
        #expect(SharedMark.received(note).label == "No longer shared with you")
        #expect(WorkspaceWindowModel.message(for: .viewOnly(owner: nil), startingSentence: false)
            == "its owner shares this note with you to view only.")
    }
}
