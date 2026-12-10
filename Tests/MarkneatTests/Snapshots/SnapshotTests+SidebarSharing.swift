import AppKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The sidebar's marks on the notes this person shares.
extension SnapshotTests {
    @Test
    @MainActor
    func sidebarSharedNotes() async throws {
        let app = TestApp(sharesNotes: true)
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
}
