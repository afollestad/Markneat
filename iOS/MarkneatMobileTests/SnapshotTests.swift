import MarkneatKit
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
        let services = MobileServices(profile: profile).services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects/Garden"), withIntermediateDirectories: true)
        for file in ["Ideas.md", "Reading List.md", "Projects/Garden/Plan.md"] {
            try Data("# \(file)\n".utf8).write(to: root.appendingPathComponent(file))
        }
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services)
        await model.activate()?.value
        model.setExpanded(true, folder: "Projects")
        await model.load("Projects")

        try assertMobileSnapshot(WorkspaceScreen(model: model))
        await model.deactivate()
    }
}
