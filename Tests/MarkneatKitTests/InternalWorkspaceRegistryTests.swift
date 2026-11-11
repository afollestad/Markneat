import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

@MainActor
struct InternalWorkspaceRegistryTests {
    @Test
    func firstLaunchCreatesNotesWithItsWelcome() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }

        let registry = InternalWorkspaceRegistry(profile: profile)
        #expect(registry.workspaces == [InternalWorkspace(id: .notes, name: "Notes", folderName: "Notes")])
        #expect(registry.lastUsedID == .notes)
        let welcome = try #require(registry.directory(for: .notes)).appendingPathComponent("Welcome.md")
        #expect(try contents(of: welcome) == WelcomeTemplate.markdown)
        #expect(FileManager.default.fileExists(atPath: profile.workspaceRegistryURL.path))
    }

    @Test
    func welcomeIsWrittenOnlyOnce() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let welcome = try #require(InternalWorkspaceRegistry(profile: profile).directory(for: .notes)).appendingPathComponent("Welcome.md")
        try FileManager.default.removeItem(at: welcome)

        _ = InternalWorkspaceRegistry(profile: profile)
        #expect(!FileManager.default.fileExists(atPath: welcome.path))
    }

    @Test
    func createsRenamesAndDeletesWorkspaces() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)

        let work = try registry.create(named: "  Work ")
        #expect(work.name == "Work")
        #expect(throws: WorkspaceRegistryError.nameTaken) { try registry.create(named: "work") }
        #expect(throws: WorkspaceRegistryError.emptyName) { try registry.create(named: " ") }
        let directory = try #require(registry.directory(for: work.id))
        try Data("x".utf8).write(to: directory.appendingPathComponent("Plan.md"))

        try registry.rename(work.id, to: "Work/Play: 2026")
        let renamed = try #require(registry.workspace(work.id))
        #expect(renamed.name == "Work/Play: 2026")
        #expect(renamed.folderName == "Work-Play- 2026")
        let moved = try #require(registry.directory(for: work.id))
        #expect(try contents(of: moved.appendingPathComponent("Plan.md")) == "x")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(registry.workspaces.map(\.name) == ["Notes", "Work/Play: 2026"])

        try registry.delete(work.id)
        #expect(registry.workspaces.map(\.id) == [.notes])
        #expect(!FileManager.default.fileExists(atPath: moved.path))
        #expect(throws: WorkspaceRegistryError.lastWorkspace) { try registry.delete(.notes) }
    }

    @Test
    func renamingOnlyTheCaseRenamesTheFolder() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)

        try registry.rename(.notes, to: "notes")
        #expect(registry.workspace(.notes)?.folderName == "notes")
        let names = try FileManager.default.contentsOfDirectory(atPath: profile.workspacesDirectory.path)
        #expect(names == ["notes"])
    }

    @Test
    func folderNamesStayUniqueAgainstOtherFolders() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)

        let first = try registry.create(named: "A:B")
        let second = try registry.create(named: "A/B")
        let hidden = try registry.create(named: ".config")
        #expect(first.folderName == "A-B")
        #expect(second.folderName == "A-B 2")
        #expect(hidden.folderName == "config")
    }

    @Test
    func remembersTheLastUsedWorkspace() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        InternalWorkspaceRegistry(profile: profile).markUsed(work.id)

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.lastUsed == work)
        try reloaded.delete(work.id)
        #expect(reloaded.lastUsedID == .notes)
    }

    @Test
    func adoptsFoldersMissingFromTheList() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        _ = InternalWorkspaceRegistry(profile: profile)
        try FileManager.default.createDirectory(at: profile.workspacesDirectory.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: profile.workspaceRegistryURL)

        let registry = InternalWorkspaceRegistry(profile: profile)
        #expect(registry.workspaces.map(\.name) == ["Archive", "Notes"])
        #expect(registry.workspace(.notes)?.folderName == "Notes")
    }

    @Test
    func undecodableListIsBackedUpBeforeItsRewritten() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        _ = InternalWorkspaceRegistry(profile: profile)
        try Data("{ not json".utf8).write(to: profile.workspaceRegistryURL)

        let registry = InternalWorkspaceRegistry(profile: profile)
        #expect(registry.workspaces.map(\.id) == [.notes])
        let names = try FileManager.default.contentsOfDirectory(atPath: profile.applicationSupportDirectory.path)
        #expect(names.contains { $0.hasPrefix("workspaces.corrupt-") })
    }

    @Test
    func malformedEntryLeavesTheOthersTheirIDs() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let json = """
        {"lastUsed":"\(work.id.rawValue)","workspaces":[{"name":42},\
        {"folderName":"Work","id":"\(work.id.rawValue)","name":"Work"}]}
        """
        try Data(json.utf8).write(to: profile.workspaceRegistryURL)

        let registry = InternalWorkspaceRegistry(profile: profile)
        #expect(registry.workspace(work.id)?.name == "Work")
        #expect(registry.lastUsedID == work.id)
        #expect(registry.workspaces.map(\.name) == ["Notes", "Work"])
        let names = try FileManager.default.contentsOfDirectory(atPath: profile.applicationSupportDirectory.path)
        #expect(names.contains { $0.hasPrefix("workspaces.corrupt-") })
    }
}
