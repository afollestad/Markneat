import AppKit
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The sidebar's marks on shared notes.
extension SnapshotTests {
    @Test
    @MainActor
    func sidebarSharedNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        app.services.settings.update { $0.checksSpelling = false }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        for name in ["Trip Plan", "Groceries", "Reading List"] {
            try Data("# \(name)\n".utf8).write(to: root.appendingPathComponent(name + ".md"))
        }
        let audiences = ["Trip Plan.md": ShareAudience(people: 2, byLink: false), "Reading List.md": ShareAudience(people: 0, byLink: true)]
        sync.sharedNotes = [.notes: audiences]
        let window = await app.window(.internal(.notes))

        assertBothAppearances(SidebarView(model: window), size: CGSize(width: 260, height: 200))
        await window.deactivate()
    }

    @Test
    @MainActor
    func sidebarReceivedNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        app.services.settings.update { $0.checksSpelling = false }
        let root = try #require(app.services.workspaces.directory(for: .notes))
        for name in ["Trip Plan", "Recipes", "Budget", "Old Minutes"] {
            try Data("# \(name)\n".utf8).write(to: root.appendingPathComponent(name + ".md"))
        }
        sync.sharedNotes = [.notes: ["Trip Plan.md": ShareAudience(people: 2, byLink: false)]]
        let share = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "share")
        sync.receivedNotes = [.notes: [
            "Recipes.md": ReceivedNote(ownerName: "Ann", isReadOnly: true, canInvite: false, isDetached: false, share: share),
            "Budget.md": ReceivedNote(ownerName: "Ann", isReadOnly: false, canInvite: true, isDetached: false, share: share),
            "Old Minutes.md": ReceivedNote(ownerName: nil, isReadOnly: false, canInvite: false, isDetached: true, share: share)
        ]]
        let window = await app.window(.internal(.notes))

        assertBothAppearances(SidebarView(model: window), size: CGSize(width: 260, height: 220))
        await window.deactivate()
    }
}
