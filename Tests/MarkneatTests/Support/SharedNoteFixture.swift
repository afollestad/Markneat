import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The note `placeSharedNote(in:image:)` places, another person's share.
let sharedNoteRoot = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "file-plan")

/// Syncs `app` over a stub with `Trips/Plan.md` placed in Notes, which "owner" shares with this account with the
/// image it shows (`assets/<image>.png`), as once it arrived; and `Archive`, a folder of the person's own.
@MainActor
func placeSharedNote(in app: TestApp, image name: String = "p") async throws -> (sync: WorkspaceSync, notes: URL) {
    let sync = WorkspaceSync.stubbed(for: app, sharedTransport: StubSyncTransport())
    app.services.iCloud = ICloudSyncModel(
        sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil
    )
    let notes = try #require(app.services.workspaces.directory(for: .notes))
    try FileManager.default.createDirectory(at: notes.appendingPathComponent("Trips/assets"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: notes.appendingPathComponent("Archive"), withIntermediateDirectories: true)
    try Data("![p](assets/\(name).png)\n".utf8).write(to: notes.appendingPathComponent("Trips/Plan.md"))
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: notes.appendingPathComponent("Trips/assets/\(name).png"))
    app.services.iCloud.start()
    try await waitUntil { sync.isStarted && sync.status != .syncing && sync.shared?.store != nil }
    let shared = try #require(sync.shared)
    // The account's own sync took them as its own at launch, which it doesn't once they're claimed.
    let store = try #require(sync.store)
    for (id, entry) in store.entries(in: .workspace(.notes)) where entry.path.hasPrefix("Trips/") {
        store.setEntry(id, nil)
    }
    let image = SyncRecordID(zone: sharedNoteRoot.zone, name: "file-p")
    var note = SyncBaseStore.Base()
    note.path = "Plan.md"
    note.name = "Plan.md"
    note.shareName = "share-plan"
    var media = SyncBaseStore.Base()
    media.path = "assets/\(name).png"
    media.name = "\(name).png"
    media.parent = sharedNoteRoot.name
    shared.store?.setBase(sharedNoteRoot, note)
    shared.store?.setBase(image, media)
    shared.store?.setEntry(sharedNoteRoot, SyncBaseStore.Entry(path: "Trips/Plan.md", isFolder: false))
    shared.store?.setEntry(image, SyncBaseStore.Entry(path: "Trips/assets/\(name).png", isFolder: false))
    shared.setPlaced(SharePlacement(workspace: .notes, folder: "Trips"), of: sharedNoteRoot)
    return (sync, notes)
}

/// Says the share of `placeSharedNote(in:)`'s note lets this account view it only, or edit it too.
@MainActor
func setSharedNoteReadOnly(_ isReadOnly: Bool, in sync: WorkspaceSync) throws {
    let shared = try #require(sync.shared)
    let share = SyncBaseStore.Share(
        participantCount: 1, byLink: false, title: "Plan", ownerName: "Ann", isReadOnly: isReadOnly, canInvite: false
    )
    shared.store?.setShare(SyncRecordID(zone: sharedNoteRoot.zone, name: "share-plan"), share)
    shared.publishReceivedNotes()
}
