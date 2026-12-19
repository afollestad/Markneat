import Foundation
import Observation
import Synchronization
import Testing

@testable import MarkneatKit

@MainActor
struct WorkspaceStateStoreTests {
    private let notes = WorkspaceRef.internal(.notes)

    @Test
    func persistsEachWorkspacesStateAndDropsDefaults() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        let folder = WorkspaceRef.folder(FolderLocation(path: "/tmp/Docs", bookmark: Data()))

        store.update(notes) { $0.selectedFile = "Welcome.md" }
        store.setAutoNamed(true, "Untitled.md", in: folder)
        store.update(folder) { $0.showsSidebar = false }
        let reloaded = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        #expect(reloaded.state(for: notes).selectedFile == "Welcome.md")
        #expect(reloaded.isAutoNamed("Untitled.md", in: folder))
        #expect(!reloaded.isAutoNamed("Untitled.md", in: notes))

        reloaded.update(notes) { $0.selectedFile = nil }
        #expect(reloaded.states[WorkspaceStateStore.key(for: notes)] == nil)
    }

    @Test
    func unobservedPinsFollowEveryWriteWithoutTellingTheReader() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        store.setPinned(true, "Plan.md", in: notes)
        let reloaded = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        #expect(reloaded.unobservedPins(in: notes) == ["Plan.md"])

        let told = Mutex(false)
        _ = withObservationTracking { reloaded.unobservedPins(in: notes) } onChange: { told.withLock { $0 = true } }
        reloaded.itemMoved(from: "Plan.md", to: "Trips/Plan.md", in: notes)
        #expect(reloaded.unobservedPins(in: notes) == ["Trips/Plan.md"])
        #expect(!told.withLock { $0 })
    }

    @Test
    func tagFiltersPersistAndAnUnreadableOneLosesNothingElse() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        store.update(notes) { $0.tagFilters = ["travel", "Japan"] }
        #expect(WorkspaceStateStore(fileURL: profile.workspaceStateURL).state(for: notes).tagFilters == ["travel", "Japan"])

        let json = Data(#"{"selectedFile": "A.md", "tagFilters": "travel"}"#.utf8)
        let state = try JSONDecoder().decode(WorkspaceViewState.self, from: json)
        #expect(state.selectedFile == "A.md")
        #expect(state.tagFilters.isEmpty)
    }

    @Test
    func movingAFolderCarriesItsMarksAlong() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        store.update(notes) { state in
            state.selectedFile = "Trips/Japan.md"
            state.expandedFolders = ["Trips", "Trips/2025", "Tripsy"]
            state.autoNamedFiles = ["Trips/Untitled.md", "Tripsy.md"]
        }

        store.itemMoved(from: "Trips", to: "Travel/Trips", in: notes)
        let moved = store.state(for: notes)
        #expect(moved.selectedFile == "Travel/Trips/Japan.md")
        #expect(moved.expandedFolders == ["Travel/Trips", "Travel/Trips/2025", "Tripsy"])
        #expect(moved.autoNamedFiles == ["Travel/Trips/Untitled.md", "Tripsy.md"])

        store.itemRemoved("Travel", in: notes)
        let removed = store.state(for: notes)
        #expect(removed.selectedFile == nil)
        #expect(removed.expandedFolders == ["Tripsy"])
        #expect(removed.autoNamedFiles == ["Tripsy.md"])
    }

    @Test
    func pinsFollowMovesAndComeBackWithTheirMarks() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        store.setPinned(true, "Trips/Japan.md", in: notes)
        store.setPinned(true, "Tripsy.md", in: notes)
        #expect(WorkspaceStateStore(fileURL: profile.workspaceStateURL).isPinned("Trips/Japan.md", in: notes))

        store.itemMoved(from: "Trips", to: "Travel/Trips", in: notes)
        #expect(store.state(for: notes).pinnedFiles == ["Travel/Trips/Japan.md", "Tripsy.md"])

        let marks = store.marks(within: "Travel", in: notes)
        #expect(marks.pinned == ["Travel/Trips/Japan.md"])
        store.itemRemoved("Travel", in: notes)
        #expect(store.state(for: notes).pinnedFiles == ["Tripsy.md"])
        store.restore(marks, in: notes)
        #expect(store.state(for: notes).pinnedFiles == ["Travel/Trips/Japan.md", "Tripsy.md"])

        store.setPinned(false, "Tripsy.md", in: notes)
        #expect(store.state(for: notes).pinnedFiles == ["Travel/Trips/Japan.md"])
    }

    @Test
    func onlyAFolderWorkspaceForgetsThePinOfAFileGoneElsewhere() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        let folder = WorkspaceRef.folder(FolderLocation(path: "/tmp/Docs", bookmark: Data()))
        store.setPinned(true, "A.md", in: folder)
        store.setPinned(true, "A.md", in: notes)
        #expect(store.markedFiles(in: folder) == ["A.md"])
        #expect(store.markedFiles(in: notes).isEmpty)

        store.forgetMarks(of: ["A.md"], in: folder)
        store.forgetMarks(of: ["A.md"], in: notes)
        #expect(!store.isPinned("A.md", in: folder))
        #expect(store.isPinned("A.md", in: notes))
    }

    @Test
    func anUnreadablePinListLosesNothingElse() throws {
        let state = try JSONDecoder().decode(WorkspaceViewState.self, from: Data(#"{"pinnedFiles": 3, "showsSource": true}"#.utf8))
        #expect(state.pinnedFiles.isEmpty)
        #expect(state.showsSource)
    }

    @Test
    func movedFolderWorkspaceKeepsItsState() {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let store = WorkspaceStateStore(fileURL: profile.workspaceStateURL)
        let old = WorkspaceRef.folder(FolderLocation(path: "/tmp/Old", bookmark: Data()))
        let new = WorkspaceRef.folder(FolderLocation(path: "/tmp/New", bookmark: Data()))
        store.update(old) { $0.selectedFile = "a.md" }

        store.workspaceMoved(from: old, to: new)
        #expect(store.state(for: new).selectedFile == "a.md")
        #expect(store.state(for: old).selectedFile == nil)
    }
}
