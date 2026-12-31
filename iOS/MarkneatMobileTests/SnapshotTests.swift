import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing

@testable import MarkneatMobile

/// Every image snapshot, serialized: hosted windows must never render concurrently.
@Suite(.serialized)
struct SnapshotTests {
    @Test func workspaceFiles() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        // The on-device model makes the rows wait on the machine: on CI runners they never settled within the wait below.
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let services = mobile.services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects/Garden"), withIntermediateDirectories: true)
        for file in ["Ideas.md", "Reading List.md", "Projects/Garden/Plan.md"] {
            try Data("# \(file)\n\nWhat \(file) is about.\n\n- [x] One\n- [ ] Two\n".utf8).write(to: root.appendingPathComponent(file))
        }
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services, editor: mobile.editor)
        await model.activate()?.value
        model.setExpanded(true, folder: "Projects")
        await model.load("Projects")
        let summaries = model.children(of: "").compactMap(model.summary(for:))
        let watches = summaries.map { summary in Task { await model.watch(summary) } }
        defer { watches.forEach { $0.cancel() } }
        try await waitUntil { summaries.allSatisfy { $0.state != .pending && $0.state != .loading } }

        try assertMobileSnapshot(WorkspaceScreen(model: model))
        await model.deactivate()
    }

    @Test func recentlyDeleted() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Old Projects"), withIntermediateDirectories: true)
        // Deleted hours ago, so the rows read the same however long the render takes.
        let trash = RecentlyDeletedTrash(
            directory: profile.recentlyDeleted.directory,
            ownRoot: profile.applicationSupportDirectory,
            provider: SystemTrash(),
            now: { Date(timeIntervalSinceNow: -3 * 60 * 60) }
        )
        try trash.trash(root.appendingPathComponent("Old Projects"))
        try trash.trash(root.appendingPathComponent("Welcome.md"))
        let model = RecentlyDeletedModel(services: services, trash: trash)

        try assertMobileSnapshot(RecentlyDeletedScreen(model: model))
    }

    @Test func settingsList() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services

        try assertMobileSnapshot(SettingsSheet(model: services.settingsWindow))
    }

    @Test func appearanceSettings() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services

        try assertMobileSnapshot(NavigationStack { SettingsPageScreen(page: .appearance, model: services.settingsWindow) })
    }

    @Test func appearanceSettingsAtTheLargestTextSize() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services
        // Too long for one line on an iPhone.
        services.settings.update { $0.bodyFont = .family("American Typewriter") }
        // The font menus are the middle of the page, below an iPhone's first screenful.
        let screen = SettingsPageScreen(page: .appearance, model: services.settingsWindow).defaultScrollAnchor(.center)

        try assertMobileSnapshot(NavigationStack { screen }, contentSize: .accessibilityExtraExtraExtraLarge)
    }

    @Test func iCloudSettings() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services

        try assertMobileSnapshot(NavigationStack { SettingsPageScreen(page: .iCloud, model: services.settingsWindow) })
    }

    @Test func sharedNoteWorkspaceSheet() throws {
        let workspaces = [
            InternalWorkspace(id: .notes, name: "Notes", folderName: "Notes"),
            InternalWorkspace(id: WorkspaceID(rawValue: "work"), name: "Work", folderName: "Work")
        ]
        let question = SharedNoteWorkspaceQuestion(title: "Trip Plans", turningOnSync: true)

        try assertMobileSnapshot(SharedNoteWorkspaceSheet(question: question, workspaces: workspaces, chosen: .notes) { _ in })
    }
}
