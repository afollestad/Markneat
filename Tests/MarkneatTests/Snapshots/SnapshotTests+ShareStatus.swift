import AppKit
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// A shared note's share in its status bar, and the popover it opens.
extension SnapshotTests {
    private static let shareNow = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test
    @MainActor
    func sharedNoteStatusBar() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil,
            now: { Self.shareNow }
        )
        app.services.settings.update { $0.checksSpelling = false }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip Plan\n\nPack light.\n".utf8).write(to: root.appendingPathComponent("Trip Plan.md"))
        var audience = ShareAudience(people: 2, byLink: false)
        audience.members = [
            SharePerson(name: nil, role: .owner, canEdit: true, hasAccepted: true, isCurrentUser: true),
            SharePerson(name: "Ann", role: .participant, canEdit: true, hasAccepted: true),
            SharePerson(name: "Ben", role: .participant, canEdit: false, hasAccepted: true)
        ]
        sync.sharedNotes = [.notes: ["Trip Plan.md": audience]]
        sync.sharedNoteEdits = [.notes: ["Trip Plan.md": [ShareEdit(name: "Ann", isCurrentUser: false, date: Self.shareNow - 120)]]]
        let window = await app.window(.internal(.notes))
        await window.open("Trip Plan.md")
        try await waitUntil { window.document?.isTextLoaded == true }

        assertBothAppearances(DocumentPane(model: window), size: CGSize(width: 560, height: 60))
        await window.deactivate()
    }

    @Test
    @MainActor
    func sharedNoteDetails() {
        let note = ReceivedNote(
            ownerName: "Aidan", isReadOnly: false, canInvite: true, isDetached: false, byLink: true,
            members: [
                SharePerson(name: "Aidan", role: .owner, canEdit: true, hasAccepted: true),
                SharePerson(name: "Ann", role: .participant, canEdit: true, hasAccepted: true, isCurrentUser: true),
                SharePerson(name: "Ben", role: .participant, canEdit: false, hasAccepted: true),
                SharePerson(name: nil, role: .participant, canEdit: true, hasAccepted: false)
            ],
            share: SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "share")
        )
        let edits = [
            ShareEdit(name: "Ann", isCurrentUser: true, date: Self.shareNow - 20),
            ShareEdit(name: "Aidan", isCurrentUser: false, date: Self.shareNow - 3 * 3600),
            ShareEdit(name: "Ben", isCurrentUser: false, date: Self.shareNow - 86400)
        ]

        let status = NoteShareStatus(note, edits: edits, now: Self.shareNow)

        assertBothAppearances(NoteShareDetails(status: status), size: CGSize(width: 300, height: 290))
    }
}
