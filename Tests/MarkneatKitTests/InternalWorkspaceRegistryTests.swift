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
    func aLostListGetsEachFolderBackAsTheWorkspaceItWas() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let work = try registry.create(named: "Work")
        try registry.rename(work.id, to: "Work/Play")
        try registry.rename(.notes, to: "Personal")
        let before = registry.workspaces
        // As a release before markers left it: a folder that records nothing, named as Notes' first was.
        try FileManager.default.createDirectory(at: profile.workspacesDirectory.appendingPathComponent("Notes"), withIntermediateDirectories: true)
        try FileManager.default.removeItem(at: profile.workspaceRegistryURL)

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspaces.filter { $0.folderName != "Notes" } == before)
        let unmarked = try #require(reloaded.workspaces.first { $0.folderName == "Notes" })
        #expect(unmarked.name == "Notes")
        #expect(![WorkspaceID.notes, work.id].contains(unmarked.id), "Notes' ID stays with the folder that records it")
    }

    @Test
    func aCopiedWorkspaceFolderIsAdoptedUnderAnIDOfItsOwn() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let copy = profile.workspacesDirectory.appendingPathComponent("Work copy", isDirectory: true)
        try FileManager.default.copyItem(at: profile.workspacesDirectory.appendingPathComponent("Work"), to: copy)
        #expect(WorkspaceFolderMarker.read(from: copy)?.id == work.id, "A Finder copy keeps the folder's marker")

        let adopted = try #require(InternalWorkspaceRegistry(profile: profile).workspaces.first { $0.folderName == "Work copy" })
        #expect(adopted.id != work.id)
        #expect(adopted.name == "Work copy")
        try FileManager.default.removeItem(at: profile.workspaceRegistryURL)

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspace(work.id)?.folderName == "Work")
        #expect(reloaded.workspace(adopted.id) == adopted, "The copy recorded the ID it was given")
    }

    @Test
    func aListARenameLeftBehindFollowsTheFolder() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let work = try registry.create(named: "Work")
        let stale = try Data(contentsOf: profile.workspaceRegistryURL)
        try registry.rename(work.id, to: "Projects")
        // As if saving the list failed after the folder moved.
        try stale.write(to: profile.workspaceRegistryURL)

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspace(work.id) == InternalWorkspace(id: work.id, name: "Projects", folderName: "Projects"))
        #expect(reloaded.workspaces.count == 2)
        #expect(!FileManager.default.fileExists(atPath: profile.workspacesDirectory.appendingPathComponent("Work").path))
    }

    @Test
    func foldersRenamedInFinderKeepTheirWorkspaces() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let work = try registry.create(named: "Work")
        let personal = try registry.create(named: "Personal")
        let first = try registry.create(named: "A")
        let second = try registry.create(named: "B")
        // A chain, Personal's folder taking Work's old name, and a swap.
        for (source, target) in [("Work", "Stuff"), ("Personal", "Work"), ("A", "Swap"), ("B", "A"), ("Swap", "B")] {
            try FileManager.default.moveItem(
                at: profile.workspacesDirectory.appendingPathComponent(source),
                to: profile.workspacesDirectory.appendingPathComponent(target)
            )
        }

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspace(work.id) == InternalWorkspace(id: work.id, name: "Work", folderName: "Stuff"))
        #expect(reloaded.workspace(personal.id) == InternalWorkspace(id: personal.id, name: "Personal", folderName: "Work"))
        #expect(reloaded.workspace(first.id)?.folderName == "B")
        #expect(reloaded.workspace(second.id)?.folderName == "A")
        #expect(reloaded.workspaces.count == 5)
    }

    @Test
    func aWorkspaceWhoseFolderAnotherTookGetsANewOne() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let work = try registry.create(named: "Work")
        let personal = try registry.create(named: "Personal")
        let folders = profile.workspacesDirectory
        try FileManager.default.removeItem(at: folders.appendingPathComponent("Personal"))
        try FileManager.default.moveItem(at: folders.appendingPathComponent("Work"), to: folders.appendingPathComponent("Personal"))

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspace(work.id)?.folderName == "Personal")
        let moved = try #require(reloaded.workspace(personal.id))
        #expect(moved.folderName != "Personal", "Two workspaces never share a folder")
        #expect(WorkspaceFolderMarker.read(from: folders.appendingPathComponent("Personal"))?.id == work.id)
    }

    @Test
    func aFolderInPlaceOfAWorkspacesIsLeftAndItsOwnTrashed() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let work = try registry.create(named: "Work")
        let folder = try #require(registry.directory(for: work.id))
        let moved = folder.deletingLastPathComponent().appendingPathComponent("Stuff")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

        #expect(throws: WorkspaceRegistryError.folderMoved) { try registry.rename(work.id, to: "Projects") }
        #expect(WorkspaceFolderMarker.read(from: folder) == nil)
        try registry.delete(work.id)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        #expect(!FileManager.default.fileExists(atPath: moved.path), "Its own folder goes, so the next launch can't bring it back")
        #expect(InternalWorkspaceRegistry(profile: profile).workspace(work.id) == nil)
    }

    @Test
    func aFolderMadeAgainWaitsToMergeThroughALostList() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        try FileManager.default.removeItem(at: profile.workspacesDirectory.appendingPathComponent("Work"))
        #expect(InternalWorkspaceRegistry(profile: profile).remadeFolders == [work.id])

        try FileManager.default.removeItem(at: profile.workspaceRegistryURL)
        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.remadeFolders == [work.id], "The folder's marker says so")
        reloaded.mergedRemadeFolder(work.id)
        #expect(InternalWorkspaceRegistry(profile: profile).remadeFolders.isEmpty)
    }

    @Test
    func aFolderThatCantBeMarkedStaysItsWorkspaces() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let folder = profile.workspacesDirectory.appendingPathComponent("Work")
        _ = folder.withUnsafeFileSystemRepresentation { removexattr($0, WorkspaceFolderMarker.attribute, XATTR_NOFOLLOW) }
        // A folder its marker can't be written to, as on a volume that keeps no extended attributes.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(WorkspaceFolderMarker.read(from: folder) == nil)
        #expect(reloaded.intactDirectory(for: work.id) != nil)
    }

    @Test
    func aWorkspaceWhosePathHoldsAnUnlistedWorkspacesFolderGetsANewOne() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let folder = profile.workspacesDirectory.appendingPathComponent("Work")
        // Another workspace's folder put back from the Trash in place of Work's.
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let other = WorkspaceFolderMarker(id: .make(), name: "Old")
        other.write(to: folder)

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        #expect(reloaded.workspace(work.id)?.folderName != "Work")
        #expect(reloaded.remadeFolders == [work.id], "It merges with its zone")
        #expect(reloaded.workspace(other.id) == InternalWorkspace(id: other.id, name: "Old", folderName: "Work"))
    }

    @Test
    func aMarkedFolderWhoseMarkerFailsOnceStillTellsItsOwnFromAnother() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let work = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let folder = profile.workspacesDirectory.appendingPathComponent("Work")
        let moved = profile.workspacesDirectory.appendingPathComponent("Stuff")
        // A stale name, so launch rewrites the marker, which fails.
        WorkspaceFolderMarker(id: work.id, name: "Old").write(to: folder)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: moved.path) }

        let reloaded = InternalWorkspaceRegistry(profile: profile)
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        #expect(reloaded.intactDirectory(for: work.id) == nil)
    }

    @Test
    func aCopyWhoseMarkerCantBeRewrittenStaysUnlisted() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        _ = try InternalWorkspaceRegistry(profile: profile).create(named: "Work")
        let copy = profile.workspacesDirectory.appendingPathComponent("Work copy")
        try FileManager.default.copyItem(at: profile.workspacesDirectory.appendingPathComponent("Work"), to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: copy.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path) }

        _ = InternalWorkspaceRegistry(profile: profile)
        #expect(InternalWorkspaceRegistry(profile: profile).workspaces.map(\.name) == ["Notes", "Work"], "No launch adds one")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
        #expect(InternalWorkspaceRegistry(profile: profile).workspaces.map(\.name) == ["Notes", "Work", "Work copy"])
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
