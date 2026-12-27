import Foundation
import Testing

@testable import MarkneatKit

/// Stores whose files can't be read at launch, as when a push launches the app before the device's first unlock.
@MainActor
struct UnreadStateTests {
    private let profile = AppStorageProfile.test()
    private let docs = WorkspaceRef.folder(FolderLocation(path: "/tmp/Docs", bookmark: Data()))
    private let plans = WorkspaceRef.folder(FolderLocation(path: "/tmp/Plans", bookmark: Data()))

    private func setReadable(_ isReadable: Bool, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: isReadable ? 0o600 : 0o000], ofItemAtPath: url.path)
    }

    /// Changes `store` while `url` can't be read, then again once it can.
    private func change<Store>(_ url: URL, _ store: (URL) -> Store, _ first: (Store) -> Void, _ second: (Store) -> Void) throws {
        let kept = try Data(contentsOf: url)
        try setReadable(false, url)
        let unread = store(url)
        first(unread)
        try setReadable(true, url)
        #expect(try Data(contentsOf: url) == kept)
        second(unread)
    }

    @Test
    func theOpenWindowsOutliveALaunchThatCantReadThem() throws {
        defer { profile.cleanUp() }
        RestoreSetStore(fileURL: profile.restoreSetURL).windowOpened(docs)
        try change(profile.restoreSetURL, RestoreSetStore.init) { $0.windowOpened(plans) } _: { $0.windowOpened(plans) }
        #expect(RestoreSetStore(fileURL: profile.restoreSetURL).windows == [docs, plans])
    }

    @Test
    func recentFoldersOutliveALaunchThatCantReadThem() throws {
        defer { profile.cleanUp() }
        RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL).noteOpened(docs)
        try change(profile.recentWorkspacesURL, RecentWorkspacesStore.init) { $0.noteOpened(plans) } _: { $0.noteOpened(plans) }
        #expect(RecentWorkspacesStore(fileURL: profile.recentWorkspacesURL).folders.map(\.path) == ["/tmp/Plans", "/tmp/Docs"])
    }

    @Test
    func pinsOutliveALaunchThatCantReadThem() throws {
        defer { profile.cleanUp() }
        let url = profile.workspaceStateURL
        WorkspaceStateStore(fileURL: url).setPinned(true, "A.md", in: docs)
        try change(url, WorkspaceStateStore.init) { $0.setPinned(true, "B.md", in: docs) } _: { $0.setPinned(true, "C.md", in: docs) }
        #expect(WorkspaceStateStore(fileURL: url).state(for: docs).pinnedFiles == ["A.md", "C.md"])
    }

    @Test
    func theNotesPasswordOutlivesALaunchThatCantReadIt() throws {
        defer { profile.cleanUp() }
        let url = profile.notesLockURL
        let lock = NotesLock(key: .unstretched(salt: 1), hint: nil)
        try NotesLockStore(fileURL: url).set(lock, replacing: nil)
        try change(url, NotesLockStore.init) { store in
            #expect(throws: (any Error).self) { try store.set(NotesLock(key: .unstretched(salt: 2), hint: nil), replacing: nil) }
        } _: { $0.readAgain() }
        #expect(NotesLockStore(fileURL: url).lock == lock)
    }

    @Test
    func theWorkspacesOutliveALaunchThatCantReadTheirList() throws {
        defer { profile.cleanUp() }
        let made = InternalWorkspaceRegistry(profile: profile)
        let trips = try made.create(named: "Trips")
        made.markUsed(trips.id)
        let notes = try #require(made.directory(for: .notes))
        try FileManager.default.removeItem(at: notes)

        try setReadable(false, profile.workspaceRegistryURL)
        let registry = InternalWorkspaceRegistry(profile: profile)
        #expect(registry.workspaces == [trips])
        #expect(!FileManager.default.fileExists(atPath: notes.path))
        try setReadable(true, profile.workspaceRegistryURL)
        registry.readAgain()
        #expect(registry.workspaces.map(\.id) == [.notes, trips.id])
        #expect(registry.lastUsedID == trips.id)
    }

    @Test
    func settingsFoundLateAreKept() {
        let preferences = MemoryPreferences()
        let store = SettingsStore(preferences: preferences)
        let other = MemoryPreferences()
        SettingsStore(preferences: other).update { $0.theme = .dark }
        preferences.set(other.data(forKey: SettingsStore.defaultsKey), forKey: SettingsStore.defaultsKey)
        store.update { $0.opensNotesWithDevice.toggle() }
        #expect(store.settings.theme == .dark)
    }
}
